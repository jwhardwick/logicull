/// How long to wait before setting a mouse up again after a failed attempt. Stops after a few
/// tries so a locked Mac isn't polled all night; unlocking resets it.
public struct ProbeRetry {
    private static let delays: [Double] = [1, 3, 10]
    private var attempt = 0

    public init() {}

    public mutating func nextDelay() -> Double? {
        guard attempt < Self.delays.count else { return nil }
        defer { attempt += 1 }
        return Self.delays[attempt]
    }

    public mutating func reset() { attempt = 0 }
}
