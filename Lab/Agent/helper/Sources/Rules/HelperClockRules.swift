//
//  HelperClockRules.swift
//
//  One clock for every stamp. `capture.start.agent_clock_us` is the agent clock when the service sent the message;
//  the helper stamps a frame with `agent_clock_us + (its monotonic time at capture - its monotonic time when it
//  received that message)` (PROTOCOL.md section 9). "Monotonic" here is the host-time clock, the one ScreenCaptureKit
//  and AVCapture stamp their buffers with (CMClockGetHostTimeClock), so a frame's own capture time is used, not the
//  time it happened to reach the encoder.
//
import Foundation

struct AgentClockMap: Equatable {
    var agentAtAnchorUS: UInt64
    var anchorHostSeconds: Double

    /// The agent-clock microseconds of a moment on the host-time clock. Never below zero.
    func agentMicros(hostSeconds: Double) -> UInt64 {
        let delta = (hostSeconds - anchorHostSeconds) * 1_000_000
        let v = Double(agentAtAnchorUS) + delta
        return v <= 0 ? 0 : UInt64(v.rounded())
    }
}
