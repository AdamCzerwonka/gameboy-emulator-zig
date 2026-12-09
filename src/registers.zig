pub const Flags = packed struct(u8) {
    _: u4 = 0,
    c: bool,
    h: bool,
    n: bool,
    z: bool,
};
