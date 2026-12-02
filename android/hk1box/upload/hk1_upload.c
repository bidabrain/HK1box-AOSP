/*
 * HK1 Box LAN upload: a tiny HTTP server on port 8080.
 *   GET  /                    upload page (works from any phone/PC browser)
 *   PUT  /upload?name=<file>  body = file contents
 * *.apk files are installed with `cmd package install` and then deleted; other files are
 * saved to /sdcard/Download. Runs as root from init (init.hk1box.rc), only while the
 * "LAN upload" app is open (it sets hk1.upload.enable); exits after 30 min idle.
 */
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <android/log.h>
#include <selinux/selinux.h>

#define TAG "hk1_upload"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

#define PORT 8080
#define DOWNLOAD_DIR "/data/media/0/Download"
#define APK_TMP "/data/local/tmp/hk1_upload.apk"
#define MAX_HDR 16384
#define IDLE_EXIT_SEC (30 * 60)   /* stop by itself if nobody uses it */

static const char PAGE[] =
    "<!doctype html><html><head><meta charset=utf-8>"
    "<meta name=viewport content='width=device-width,initial-scale=1'>"
    "<title>HK1 Box \xe4\xb8\x8a\xe4\xbc\xa0</title><style>"
    "body{font-family:system-ui,sans-serif;max-width:640px;margin:0 auto;padding:16px;"
    "background:#f4f5f7;color:#222}"
    "h1{font-size:22px}.box{background:#fff;border-radius:12px;padding:16px;margin:12px 0;"
    "box-shadow:0 1px 3px #0002}"
    "label.pick{display:block;border:2px dashed #888;border-radius:12px;padding:32px 8px;"
    "text-align:center;cursor:pointer;font-size:18px}"
    "input[type=file]{display:none}"
    ".row{margin:10px 0}.name{font-weight:600;word-break:break-all}"
    "progress{width:100%;height:14px}.ok{color:#1a7f37}.err{color:#c62828}"
    "pre{white-space:pre-wrap;margin:4px 0;font-size:13px}"
    "@media(prefers-color-scheme:dark){body{background:#16181c;color:#ddd}"
    ".box{background:#22252b}}"
    "</style></head><body>"
    "<h1>\xe4\xb8\x8a\xe4\xbc\xa0\xe5\x88\xb0 HK1 Box</h1>"
    "<div class=box><label class=pick>\xe7\x82\xb9\xe8\xbf\x99\xe9\x87\x8c\xe9\x80\x89\xe6\x8b\xa9"
    "\xe6\x96\x87\xe4\xbb\xb6\xef\xbc\x88\xe5\x8f\xaf\xe5\xa4\x9a\xe9\x80\x89\xef\xbc\x89"
    "<input id=f type=file multiple></label>"
    "<p>.apk \xe4\xbc\x9a\xe8\x87\xaa\xe5\x8a\xa8\xe5\xae\x89\xe8\xa3\x85\xef\xbc\x9b"
    "\xe5\x85\xb6\xe4\xbb\x96\xe6\x96\x87\xe4\xbb\xb6\xe5\xad\x98\xe5\x88\xb0 Download "
    "\xe6\x96\x87\xe4\xbb\xb6\xe5\xa4\xb9\xe3\x80\x82</p></div>"
    "<div id=list></div><script>"
    "const f=document.getElementById('f'),list=document.getElementById('list');"
    "let q=Promise.resolve();"
    "f.onchange=()=>{for(const file of f.files)q=q.then(()=>up(file));f.value='';};"
    "function up(file){return new Promise(res=>{"
    "const d=document.createElement('div');d.className='box';"
    "const n=document.createElement('div');n.className='name';n.textContent=file.name;"
    "const p=document.createElement('progress');p.max=1;p.value=0;"
    "const o=document.createElement('pre');o.textContent='\xe4\xb8\x8a\xe4\xbc\xa0\xe4\xb8\xad...';"
    "d.append(n,p,o);list.prepend(d);"
    "const x=new XMLHttpRequest();"
    "x.open('PUT','/upload?name='+encodeURIComponent(file.name));"
    "x.upload.onprogress=e=>{if(e.lengthComputable){p.value=e.loaded/e.total;"
    "if(e.loaded==e.total)o.textContent=/\\.apk$/i.test(file.name)?"
    "'\xe5\xae\x89\xe8\xa3\x85\xe4\xb8\xad...':'\xe4\xbf\x9d\xe5\xad\x98\xe4\xb8\xad...';}};"
    "x.onload=()=>{o.textContent=x.responseText;o.className=x.status==200?'ok':'err';res();};"
    "x.onerror=()=>{o.textContent='\xe8\xbf\x9e\xe6\x8e\xa5\xe5\xa4\xb1\xe8\xb4\xa5';"
    "o.className='err';res();};"
    "x.send(file);});}"
    "</script></body></html>";

static void send_all(int fd, const void* buf, size_t len) {
    const char* p = buf;
    while (len > 0) {
        ssize_t n = write(fd, p, len);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return;
        p += n;
        len -= (size_t)n;
    }
}

static void reply(int fd, int code, const char* type, const char* fmt, ...) {
    char body[8192];
    va_list ap;
    va_start(ap, fmt);
    int len = vsnprintf(body, sizeof(body), fmt, ap);
    va_end(ap);
    if (len < 0) len = 0;
    if ((size_t)len >= sizeof(body)) len = sizeof(body) - 1;
    char hdr[256];
    int hl = snprintf(hdr, sizeof(hdr),
                      "HTTP/1.1 %d %s\r\nContent-Type: %s; charset=utf-8\r\n"
                      "Content-Length: %d\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n",
                      code, code == 200 ? "OK" : "Error", type, len);
    send_all(fd, hdr, (size_t)hl);
    send_all(fd, body, (size_t)len);
}

static int hexval(int c) {
    if (c >= '0' && c <= '9') return c - '0';
    c = tolower(c);
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return -1;
}

/* Decode ?name=... into a safe base file name. Returns 0 on success. */
static int get_name(const char* query, char* out, size_t outlen) {
    const char* p = strstr(query, "name=");
    if (!p) return -1;
    p += 5;
    size_t o = 0;
    while (*p && *p != '&' && *p != ' ' && o + 1 < outlen) {
        int c = (unsigned char)*p++;
        if (c == '%' && hexval(p[0]) >= 0 && hexval(p[1]) >= 0) {
            c = hexval(p[0]) * 16 + hexval(p[1]);
            p += 2;
        } else if (c == '+') {
            c = ' ';
        }
        if (c == '/' || c == '\\') { o = 0; continue; }   /* keep only the last path part */
        if (c < 0x20 || c == 0x7f) continue;
        out[o++] = (char)c;
    }
    out[o] = 0;
    if (o == 0 || !strcmp(out, ".") || !strcmp(out, "..")) return -1;
    if (out[0] == '.') out[0] = '_';
    return 0;
}

/* Read `len` body bytes (some may already be in `pre`) into the file `fd`. */
static int recv_body(int sock, int fd, const char* pre, size_t prelen, long long len) {
    if ((long long)prelen > len) prelen = (size_t)len;
    if (prelen && write(fd, pre, prelen) != (ssize_t)prelen) return -1;
    long long left = len - (long long)prelen;
    static char buf[256 * 1024];
    while (left > 0) {
        ssize_t n = read(sock, buf, left < (long long)sizeof(buf) ? (size_t)left : sizeof(buf));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return -1;
        if (write(fd, buf, (size_t)n) != n) return -1;
        left -= n;
    }
    return 0;
}

/* Run `cmd package install -r -S <size>` with the apk on stdin; collect its output. */
static int install_apk(const char* path, long long size, char* out, size_t outlen) {
    int pfd[2];
    if (pipe(pfd)) return -1;
    pid_t pid = fork();
    if (pid == 0) {
        int in = open(path, O_RDONLY);
        if (in < 0) _exit(127);
        dup2(in, 0);
        dup2(pfd[1], 1);
        dup2(pfd[1], 2);
        close(pfd[0]);
        char sz[32];
        snprintf(sz, sizeof(sz), "%lld", size);
        execl("/system/bin/cmd", "cmd", "package", "install", "-r", "-S", sz, (char*)NULL);
        _exit(127);
    }
    close(pfd[1]);
    size_t o = 0;
    ssize_t n;
    while ((n = read(pfd[0], out + o, outlen - 1 - o)) > 0) {
        o += (size_t)n;
        if (o >= outlen - 1) break;
    }
    out[o] = 0;
    close(pfd[0]);
    int st = 0;
    if (pid < 0 || waitpid(pid, &st, 0) < 0) return -1;
    return (WIFEXITED(st) && WEXITSTATUS(st) == 0 && strstr(out, "Success")) ? 0 : -1;
}

static int ends_with_apk(const char* s) {
    size_t n = strlen(s);
    return n > 4 && !strcasecmp(s + n - 4, ".apk");
}

static void handle(int sock) {
    struct timeval tv = {.tv_sec = 60};
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    static char hdr[MAX_HDR + 1];
    size_t got = 0;
    char* end = NULL;
    while (got < MAX_HDR) {
        ssize_t n = read(sock, hdr + got, MAX_HDR - got);
        if (n <= 0) return;
        got += (size_t)n;
        hdr[got] = 0;
        if ((end = strstr(hdr, "\r\n\r\n"))) break;
    }
    if (!end) { reply(sock, 400, "text/plain", "bad request"); return; }
    *end = 0;
    const char* body = end + 4;
    size_t bodylen = got - (size_t)(body - hdr);

    char method[8] = "", target[2048] = "";
    if (sscanf(hdr, "%7s %2047s", method, target) != 2) {
        reply(sock, 400, "text/plain", "bad request");
        return;
    }

    if (!strcmp(method, "GET") && (!strcmp(target, "/") || !strncmp(target, "/?", 2))) {
        reply(sock, 200, "text/html", "%s", PAGE);
        return;
    }
    if (strcmp(method, "PUT") && strcmp(method, "POST")) {
        reply(sock, 404, "text/plain", "not found");
        return;
    }
    if (strncmp(target, "/upload?", 8)) {
        reply(sock, 404, "text/plain", "not found");
        return;
    }

    char name[256];
    if (get_name(target + 8, name, sizeof(name))) {
        reply(sock, 400, "text/plain", "\xe6\x96\x87\xe4\xbb\xb6\xe5\x90\x8d\xe6\x97\xa0\xe6\x95\x88");
        return;
    }
    long long len = -1;
    for (char* l = strstr(hdr, "\r\n"); l; l = strstr(l + 2, "\r\n")) {
        if (!strncasecmp(l + 2, "Content-Length:", 15)) len = atoll(l + 17);
    }
    if (len < 0) { reply(sock, 411, "text/plain", "Content-Length required"); return; }

    int apk = ends_with_apk(name);
    char final_path[512];
    snprintf(final_path, sizeof(final_path), "%s/%s", DOWNLOAD_DIR, name);
    const char* path = apk ? APK_TMP : final_path;
    char tmp[540];
    snprintf(tmp, sizeof(tmp), "%s.part", path);

    struct statfs sf;
    if (!statfs("/data", &sf) && (long long)sf.f_bavail * sf.f_bsize < len + 64LL * 1024 * 1024) {
        reply(sock, 507, "text/plain",
              "\xe7\xa9\xba\xe9\x97\xb4\xe4\xb8\x8d\xe8\xb6\xb3\xef\xbc\x88\xe5\x89\xa9 %lld MB\xef\xbc\x89",
              (long long)sf.f_bavail * sf.f_bsize >> 20);
        return;
    }

    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0660);
    if (fd < 0) { reply(sock, 500, "text/plain", "open: %s", strerror(errno)); return; }
    int rc = recv_body(sock, fd, body, bodylen, len);
    if (close(fd) || rc) {
        unlink(tmp);
        reply(sock, 500, "text/plain", "\xe4\xb8\x8a\xe4\xbc\xa0\xe4\xb8\xad\xe6\x96\xad");
        return;
    }
    if (rename(tmp, path)) {
        unlink(tmp);
        reply(sock, 500, "text/plain", "rename: %s", strerror(errno));
        return;
    }

    if (apk) {
        char out[4096];
        LOGI("installing %s (%lld bytes)", name, len);
        int ok = install_apk(path, len, out, sizeof(out)) == 0;
        unlink(path);
        LOGI("%s: %s", name, ok ? "installed" : out);
        if (ok)
            reply(sock, 200, "text/plain", "\xe2\x9c\x93 \xe5\xb7\xb2\xe5\xae\x89\xe8\xa3\x85");
        else
            reply(sock, 500, "text/plain", "\xe5\xae\x89\xe8\xa3\x85\xe5\xa4\xb1\xe8\xb4\xa5\xef\xbc\x9a%s",
                  out);
        return;
    }

    /* Match the Download folder's owner and SELinux label so apps can read the file. */
    struct stat ds;
    if (!stat(DOWNLOAD_DIR, &ds)) {
        if (chown(path, ds.st_uid, ds.st_gid)) LOGE("chown %s: %s", path, strerror(errno));
    }
    chmod(path, 0660);
    char* con = NULL;
    if (getfilecon(DOWNLOAD_DIR, &con) > 0) {
        setfilecon(path, con);
        freecon(con);
    }
    /* Let MediaStore see it. */
    pid_t pid = fork();
    if (pid == 0) {
        char uri[600];
        snprintf(uri, sizeof(uri), "file:///sdcard/Download/%s", name);
        int nul = open("/dev/null", O_RDWR);
        dup2(nul, 1);
        dup2(nul, 2);
        execl("/system/bin/am", "am", "broadcast", "-a",
              "android.intent.action.MEDIA_SCANNER_SCAN_FILE", "-d", uri, (char*)NULL);
        _exit(127);
    }
    if (pid > 0) waitpid(pid, NULL, 0);
    LOGI("saved %s (%lld bytes)", final_path, len);
    reply(sock, 200, "text/plain",
          "\xe2\x9c\x93 \xe5\xb7\xb2\xe4\xbf\x9d\xe5\xad\x98\xe5\x88\xb0 Download/%s", name);
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    signal(SIGCHLD, SIG_DFL);
    int s = socket(AF_INET6, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (s < 0) { LOGE("socket: %s", strerror(errno)); return 1; }
    int one = 1, zero = 0;
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    setsockopt(s, IPPROTO_IPV6, IPV6_V6ONLY, &zero, sizeof(zero));
    struct sockaddr_in6 a = {.sin6_family = AF_INET6, .sin6_port = htons(PORT),
                             .sin6_addr = IN6ADDR_ANY_INIT};
    if (bind(s, (struct sockaddr*)&a, sizeof(a)) || listen(s, 8)) {
        LOGE("bind/listen :%d: %s", PORT, strerror(errno));
        return 1;
    }
    LOGI("listening on :%d", PORT);
    int children = 0;
    time_t last = time(NULL);
    for (;;) {
        /* Reap finished uploads; an upload in progress counts as activity. */
        while (waitpid(-1, NULL, WNOHANG) > 0) children--;
        if (children > 0) last = time(NULL);
        if (time(NULL) - last >= IDLE_EXIT_SEC) {
            LOGI("idle for %d min, exiting", IDLE_EXIT_SEC / 60);
            return 0;
        }
        struct pollfd pf = {.fd = s, .events = POLLIN};
        if (poll(&pf, 1, 10 * 1000) <= 0) continue;
        int c = accept4(s, NULL, NULL, SOCK_CLOEXEC);
        if (c < 0) continue;
        last = time(NULL);
        pid_t pid = fork();
        if (pid > 0) children++;
        if (pid == 0) {
            close(s);
            handle(c);
            shutdown(c, SHUT_WR);
            close(c);
            _exit(0);
        }
        close(c);
    }
}
