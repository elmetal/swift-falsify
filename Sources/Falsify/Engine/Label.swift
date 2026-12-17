/// Identifiers for the kinds of spans in a choice sequence.
///
/// Labels are derived from the structure of a generator, so two generators built the same way share
/// a label. The shrinker uses them to recognize interchangeable regions, such as the elements of
/// one array.
enum Label {
    static let custom = named("custom")
    static let constant = named("constant")
    static let map = named("map")
    static let flatMap = named("flatMap")
    static let filter = named("filter")
    static let zip = named("zip")
    static let oneOf = named("oneOf")
    static let weighted = named("weighted")
    static let element = named("element")
    static let integer = named("integer")
    static let boolean = named("boolean")
    static let float = named("float")
    static let string = named("string")
    static let scalar = named("scalar")
    static let bytes = named("bytes")
    static let array = named("array")
    static let set = named("set")
    static let dictionary = named("dictionary")
    static let optional = named("optional")
    static let repetitionElement = named("repetitionElement")
    static let repetitionStop = named("repetitionStop")

    /// The FNV-1a hash of a name.
    static func named(_ name: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in name.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// Combines two labels into the label of a generator built from both.
    static func mix(_ first: UInt64, _ second: UInt64) -> UInt64 {
        var hash = first &* 0x9E37_79B9_7F4A_7C15
        hash ^= second &+ 0x9E37_79B9_7F4A_7C15 &+ (hash << 6) &+ (hash >> 2)
        return hash
    }
}
