import Foundation
import MoshTransport

public struct MoshEndpoint: Sendable, Hashable, Codable {
    public var host: String
    public var port: UInt16
    public var keyBase64_22: String

    public init(host: String, port: UInt16, keyBase64_22: String) {
        self.host = host
        self.port = port
        self.keyBase64_22 = keyBase64_22
    }
}

public struct MoshClientConfig: Sendable, Hashable, Codable {
    public var sendMinDelayMs: UInt32
    public var maxReceiveStates: Int
    public var ackIntervalMs: UInt32
    public var ackDelayMs: UInt32
    public var networkTimeoutMs: UInt32
    public var maxRetransmitCount: UInt32
    public var initialRtoMs: UInt32
    public var maxRtoMs: UInt32
    public var heartbeatIntervalMs: UInt32
    public var mtu: Int
    public var localPort: UInt16?
    public var useNetworkCrypto: Bool

    public init(
        sendMinDelayMs: UInt32 = 8,
        maxReceiveStates: Int = 1024,
        ackIntervalMs: UInt32 = 3000,
        ackDelayMs: UInt32 = 100,
        networkTimeoutMs: UInt32 = 30_000,
        maxRetransmitCount: UInt32 = 32,
        initialRtoMs: UInt32 = 600,
        maxRtoMs: UInt32 = 4_000,
        heartbeatIntervalMs: UInt32 = 3_000,
        mtu: Int = 1200,
        localPort: UInt16? = nil,
        useNetworkCrypto: Bool = true
    ) {
        self.sendMinDelayMs = sendMinDelayMs
        self.maxReceiveStates = max(1, maxReceiveStates)
        self.ackIntervalMs = ackIntervalMs
        self.ackDelayMs = ackDelayMs
        self.networkTimeoutMs = max(500, networkTimeoutMs)
        self.maxRetransmitCount = max(1, maxRetransmitCount)
        self.initialRtoMs = max(50, initialRtoMs)
        self.maxRtoMs = max(self.initialRtoMs, maxRtoMs)
        self.heartbeatIntervalMs = max(250, heartbeatIntervalMs)
        self.mtu = max(128, mtu)
        self.localPort = localPort
        self.useNetworkCrypto = useNetworkCrypto
    }
}

public struct MoshSnapshot: Sendable, Hashable, Codable {
    public var endpoint: MoshEndpoint
    public var transportState: Data
    public var createdAtMs: UInt64
    public var schemaVersion: UInt16

    public init(endpoint: MoshEndpoint, transportState: Data, createdAtMs: UInt64, schemaVersion: UInt16 = 1) {
        self.endpoint = endpoint
        self.transportState = transportState
        self.createdAtMs = createdAtMs
        self.schemaVersion = schemaVersion
    }
}

public enum MoshHostOp: Sendable, Hashable, Codable {
    case hostBytes(Data)
    case resize(cols: Int32, rows: Int32)
    case echoAck(UInt64)
}

public enum MoshClientOp: Sendable, Hashable, Codable {
    case keystrokes(Data)
    case resize(cols: Int32, rows: Int32)
}

/// Optional callbacks an embedder can install on a MoshClientSession
/// to drive a typing predictor (or any other observer of
/// keystroke-flight + RTT events). All closures default to no-op so
/// embedders that don't care about prediction pay zero cost.
///
/// `MoshHostOp.echoAck(UInt64)` (already exposed on `hostOpStream`)
/// is the symmetric inbound signal — the server confirming "I
/// processed your input up to N." Predictors typically use that
/// to retire pending entries; no separate hook needed.
public struct MoshSessionPredictorHooks: Sendable {
    /// Fired immediately after a keystroke `MoshClientOp` has been
    /// encoded and sent. The predictor uses (stateNum, bytes) to
    /// add an entry to its pending-predictions queue keyed by
    /// stateNum, and `srttMs` to gate visibility adaptively.
    public var onKeystrokeEnqueued: @Sendable (
        _ stateNum: UInt64,
        _ bytes: Data,
        _ srttMs: Double?
    ) -> Void

    /// Fired when a fresh RTT sample updates the smoothed RTT
    /// estimate. Used by the predictor for visibility-gating
    /// hysteresis when the user isn't actively typing.
    public var onRttSampleReceived: @Sendable (_ ms: Double) -> Void

    public init(
        onKeystrokeEnqueued: @escaping @Sendable (UInt64, Data, Double?) -> Void = { _, _, _ in },
        onRttSampleReceived: @escaping @Sendable (Double) -> Void = { _ in }
    ) {
        self.onKeystrokeEnqueued = onKeystrokeEnqueued
        self.onRttSampleReceived = onRttSampleReceived
    }
}

public protocol MoshHostOpSink: Sendable {
    func apply(hostOps: [MoshHostOp]) async
}

public enum MoshSessionError: Error, Sendable {
    case invalidEndpoint
    case notStarted
    case badSnapshotSchema(UInt16)
    case decodeFailure
    case encodeFailure
    case sessionFailed(MoshSessionFailure)
}

struct SessionStateBlob: Sendable, Codable, Hashable {
    var config: MoshClientConfig
    var transport: TransportRuntimeSnapshot
    var pendingHostOps: [MoshHostOp]
}

public enum MoshSessionState: Sendable, Hashable, Codable {
    case idle
    case starting
    case running
    case stopping
    case stopped
    case failed(MoshSessionFailure)
}

public enum MoshSessionFailure: Sendable, Hashable, Codable, Error {
    case timeout(timeoutMs: UInt32)
    case protocolViolation(String)
    case authenticationFailure(String)
    case retryLimitExceeded(stateNum: UInt64, retryCount: UInt32)
    case circuitBreakerTripped(consecutiveFailures: UInt32, message: String)
    case transportFailure(String)
}
