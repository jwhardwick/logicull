import Foundation

/// The wire under a `HIDPPChannel`: an IOKit device in the app, a fake in tests.
public protocol HIDPPTransport: AnyObject {
    var name: String { get }
    var transport: String { get }
    var onReport: (([UInt8]) -> Void)? { get set }
    func write(_ bytes: [UInt8]) -> Bool
    func close()
}

/// Runs a work item after a delay. The app uses the main queue; tests use a virtual clock.
public typealias HIDPPSchedule = (_ delay: TimeInterval, _ item: DispatchWorkItem) -> Void
