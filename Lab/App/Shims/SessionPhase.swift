//
//  SessionPhase.swift (shim)
//
//  Greenroom's App/SessionPhase.swift pulls in ButtonReasons, MeetingMode and the layout types, which are
//  Zoom-side. The shared StayAwake / StayAwakeRules read only these two flags, so Lab declares just them.
//  Lab does not drive StayAwake through `update(phase:)`; it calls begin() and end() around a take.
//
import Foundation

struct SessionPhase: Equatable {
    var isRecording = false
    var isSavingRecording = false
}
