package com.hk1box.remote

/** HID usage pages the Bluetooth mode sends keys on. */
enum class HidPage { KEYBOARD, CONSUMER }

/**
 * The remote's keys: the NEC command for infrared ([ir], see [Hk1Codes]) and the HID usage
 * for Bluetooth. The box's Generic.kl maps the HID usages to the same Android keys the IR
 * remote produces (consumer AC Back -> BACK, AC Home -> HOME, Menu Pick -> DPAD_CENTER, ...).
 */
enum class RemoteKey(val label: String, val ir: Int, val page: HidPage, val usage: Int) {
    POWER("电源", Hk1Codes.POWER, HidPage.CONSUMER, 0x30),
    MUTE("静音", Hk1Codes.MUTE, HidPage.CONSUMER, 0xE2),
    UP("上", Hk1Codes.UP, HidPage.KEYBOARD, 0x52),
    DOWN("下", Hk1Codes.DOWN, HidPage.KEYBOARD, 0x51),
    LEFT("左", Hk1Codes.LEFT, HidPage.KEYBOARD, 0x50),
    RIGHT("右", Hk1Codes.RIGHT, HidPage.KEYBOARD, 0x4F),
    OK("确定", Hk1Codes.OK, HidPage.CONSUMER, 0x41),          // Menu Pick -> KEY_SELECT
    BACK("返回", Hk1Codes.BACK, HidPage.CONSUMER, 0x224),     // AC Back
    HOME("主页", Hk1Codes.HOME, HidPage.CONSUMER, 0x223),     // AC Home -> KEY_HOMEPAGE
    MENU("菜单", Hk1Codes.MENU, HidPage.CONSUMER, 0x40),      // Menu -> KEY_MENU
    VOL_UP("音量+", Hk1Codes.VOL_UP, HidPage.CONSUMER, 0xE9),
    VOL_DOWN("音量-", Hk1Codes.VOL_DOWN, HidPage.CONSUMER, 0xEA),
    D0("0", Hk1Codes.digit(0), HidPage.KEYBOARD, 0x27),
    D1("1", Hk1Codes.digit(1), HidPage.KEYBOARD, 0x1E),
    D2("2", Hk1Codes.digit(2), HidPage.KEYBOARD, 0x1F),
    D3("3", Hk1Codes.digit(3), HidPage.KEYBOARD, 0x20),
    D4("4", Hk1Codes.digit(4), HidPage.KEYBOARD, 0x21),
    D5("5", Hk1Codes.digit(5), HidPage.KEYBOARD, 0x22),
    D6("6", Hk1Codes.digit(6), HidPage.KEYBOARD, 0x23),
    D7("7", Hk1Codes.digit(7), HidPage.KEYBOARD, 0x24),
    D8("8", Hk1Codes.digit(8), HidPage.KEYBOARD, 0x25),
    D9("9", Hk1Codes.digit(9), HidPage.KEYBOARD, 0x26);

    companion object {
        fun digit(n: Int): RemoteKey = entries.first { it.name == "D$n" }
    }
}

/** A way of sending [RemoteKey]s to the box: infrared or Bluetooth. */
interface RemoteLink {
    /** Called on finger down; [repeat] keys keep firing while held. */
    fun press(key: RemoteKey, repeat: Boolean, onResult: (Boolean) -> Unit)

    /** Called on finger up. */
    fun release()
}
