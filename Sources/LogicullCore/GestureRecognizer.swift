/// Decides whether a thumb-button hold was a click or a swipe.
///
/// Movement is accumulated from press. The first time it travels `threshold` raw units, the
/// dominant axis picks a direction and that swipe fires once; later movement is ignored until the
/// next press. Releasing without having swiped is a click.
public struct GestureRecognizer {
    public var threshold: Int

    private var active = false
    private var fired = false
    private var x = 0
    private var y = 0

    public init(threshold: Int = 60) {
        self.threshold = threshold
    }

    public mutating func press() {
        active = true
        fired = false
        x = 0
        y = 0
    }

    public mutating func move(dx: Int, dy: Int) -> ThumbGesture? {
        guard active, !fired else { return nil }
        x += dx
        y += dy
        guard x * x + y * y >= threshold * threshold else { return nil }
        fired = true
        if abs(x) > abs(y) { return x > 0 ? .right : .left }
        return y > 0 ? .down : .up
    }

    public mutating func release() -> ThumbGesture? {
        guard active else { return nil }
        active = false
        return fired ? nil : .click
    }
}
