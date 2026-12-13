public struct ReleaseVersion: Comparable, CustomStringConvertible, Sendable {
    private let components: [Int]

    public init?(_ value: String) {
        let tag = value.first == "v" ? value.dropFirst() : value[...]
        let parts = tag.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard let number = Int(part), number >= 0, String(number) == part else { return nil }
            numbers.append(number)
        }
        components = numbers
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }

    public var description: String { components.map(String.init).joined(separator: ".") }
}
