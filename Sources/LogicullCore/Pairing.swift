/// What the receiver reported during pairing.
public enum PairingEvent: Equatable {
    case waiting                 // lock opened
    case paired                  // the receiver paired a device and closed the lock
    case closed(error: UInt8)    // lock closed; 0 = no error
    case failed(String)          // the receiver refused, went quiet or was unplugged
}

/// The pairing window's state.
public enum PairingState: Equatable {
    case idle, waiting, paired
    case failed(String)

    public func next(_ event: PairingEvent) -> PairingState {
        guard self == .waiting else { return self }   // late news about a cancelled or finished attempt
        switch event {
        case .waiting: return .waiting
        case .paired: return .paired
        case .closed(let error): return error == 0 ? .idle : .failed(Self.message(for: error))
        case .failed(let message): return .failed(message)
        }
    }

    static func message(for error: UInt8) -> String {
        switch error {
        case 1: return "Timed out. Make sure the light is flashing quickly, then try again."
        case 2: return "This device can't pair with this receiver."
        case 3: return "The receiver already has six devices paired."
        case 6: return "The mouse didn't finish connecting. Try again."
        default: return "Pairing failed (code \(error)). Try again."
        }
    }
}
