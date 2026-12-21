void check(string input, string? want) {
    var got = LumenSettings.BindingText.normalize(input);
    if (got != want) error("normalize(%s) = %s, want %s", input, got ?? "null", want ?? "null");
}

void main() {
    check("lclick+super+shift", "<shift> <super> BTN_LEFT");
    check("<shift><super><BTN_LEFT>", "<shift> <super> BTN_LEFT");
    check("Super", "<super>");
    check("win + q", "<super> KEY_Q");
    check("ctrl alt key_t", "<ctrl> <alt> KEY_T");
    check("prtsc", "KEY_SYSRQ");
    check("mouse left click + super", "<super> BTN_LEFT");
    check("super + right mouse button", "<super> BTN_RIGHT");
    check("shift click", "<shift> BTN_LEFT");
    check("l+super", "<super> KEY_L");
    check("ctrl right click", "<ctrl> BTN_RIGHT");
    check("ctrl+rclick", "<ctrl> BTN_RIGHT");
    check("none", "");
    check("", "");
    check("super+foo", null);
    check("a+b", null);
}
