//
//  MeetingVideoSwitch.swift
//  Greenroom
//
//  The one picture source the meeting's video sender is attached to (docs/specs/studio-recording.md R69.4). It carries
//  either the plain camera picture (`ChannelCompositor.cameraOnly`, R29.1) or, with "In my video", the program's own frames
//  (R62: one renderer, never a second drawing of the screen). Because the sender stays attached to THIS object, changing
//  what it carries mid-meeting never detaches or restarts the sender: the video does not drop.
//
//  `ShareDeliveryRules.channelPicture` decides which, from a `State` the coordinator hands in and whether a program frame
//  has arrived (until then the plain camera keeps going, so there is no black frame, R69.6). The program is attached
//  only while the state wants it, which is also the program's "meeting video" viewer (R62.2); with no sinks of its own this
//  object holds nothing. The program frames come as an overlay-free sink: chat and reactions are not drawn into
//  everyone's video (Zoom has its own chat; the recording draws them from the timeline, R63.6). It is a viewer's
//  sink: in a room whose recording has its own layout, the meeting keeps getting my view.
//
import CoreMedia
import CoreVideo
import Foundation

final class MeetingVideoSwitch: StageFrameSource, StagePacedSource {
    private let plain: StageFrameSource
    private let sinks = StageSinkList()
    /// All of this under `lock`.
    private let lock = NSLock()
    private weak var program: StageFrameSource?
    /// The program we hold our sink on right now (nil: none).
    private var attachedProgram: StageFrameSource?
    private var state = ShareDeliveryRules.State()
    private var programHasFrame = false
    private var plainAttached = false
    /// Paced: whether the last picture asked for was the plain camera.
    private var drewPlain = true

    private lazy var plainSink = PlainTap(owner: self)
    private lazy var programSink = ProgramTap(owner: self)

    var outputSize: CGSize { plain.outputSize }
    var frameRate: Int { plain.frameRate }

    /// Called on the render queue when the first program frame of an attachment is carried.
    var onProgramCarried: (() -> Void)?

    init(plain: StageFrameSource) { self.plain = plain }

    // MARK: StageFrameSource

    func addSink(_ sink: StageFrameSink) { sinks.add(sink); sync() }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink); sync() }

    // MARK: Control (any thread)

    /// What the meeting should carry now. Idempotent; the sender never notices.
    func configure(state: ShareDeliveryRules.State, program: StageFrameSource?) {
        lock.lock()
        self.state = state
        self.program = program
        lock.unlock()
        sync()
    }

    /// Let go of both sources.
    func stop() {
        lock.lock(); program = nil; state = ShareDeliveryRules.State(); lock.unlock()
        sync()
    }

    // MARK: The sender's clock (Greenroom Rooms): it paces the plain camera; the program keeps its own.

    func setPaced(_ paced: Bool) { (plain as? StagePacedSource)?.setPaced(paced) }

    func rest() { (plain as? StagePacedSource)?.rest() }

    func drawNow(fitting size: CGSize, again: Bool) -> Bool {
        lock.lock()
        let plainGoes = ShareDeliveryRules.channelPicture(state, programHasFrame: programHasFrame) != .program
        // Back from the program: the sender still holds the program's last picture, so draw though the camera is still.
        let back = plainGoes && !drewPlain
        drewPlain = plainGoes
        lock.unlock()
        guard plainGoes, let paced = plain as? StagePacedSource else { return true }
        return paced.drawNow(fitting: size, again: again || back)
    }

    /// True while program frames are what goes out.
    var carriesProgram: Bool {
        lock.lock(); defer { lock.unlock() }
        return ShareDeliveryRules.channelPicture(state, programHasFrame: programHasFrame) == .program
    }

    // MARK: Attachment

    private func sync() {
        lock.lock()
        let wanted = !sinks.isEmpty
        let desired: StageFrameSource? = wanted && ShareDeliveryRules.wantsProgram(state) ? program : nil
        let remove = attachedProgram !== desired ? attachedProgram : nil
        let add = attachedProgram !== desired ? desired : nil
        if remove != nil || add != nil { attachedProgram = add; programHasFrame = false }
        let attachPlain = wanted && !plainAttached
        let detachPlain = !wanted && plainAttached
        plainAttached = wanted
        lock.unlock()
        remove?.removeSink(programSink)
        add?.addSink(programSink)
        if attachPlain { plain.addSink(plainSink) }
        if detachPlain { plain.removeSink(plainSink) }
    }

    // MARK: Frames (render queues)

    fileprivate func deliver(_ frame: CVPixelBuffer, at time: CMTime, fromProgram: Bool) {
        lock.lock()
        var first = false
        if fromProgram {
            guard attachedProgram != nil else { lock.unlock(); return }   // a late frame of a program we let go
            if !programHasFrame { programHasFrame = true; first = true }
        }
        let pick = ShareDeliveryRules.channelPicture(state, programHasFrame: programHasFrame)
        let callback = first ? onProgramCarried : nil
        lock.unlock()
        callback?()
        guard (pick == .program) == fromProgram else { return }
        sinks.deliver(frame, at: time)
    }

    private final class PlainTap: StageFrameSink {
        unowned let owner: MeetingVideoSwitch
        init(owner: MeetingVideoSwitch) { self.owner = owner }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { owner.deliver(frame, at: time, fromProgram: false) }
    }

    private final class ProgramTap: StagePictureSink {
        unowned let owner: MeetingVideoSwitch
        init(owner: MeetingVideoSwitch) { self.owner = owner }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { owner.deliver(frame, at: time, fromProgram: true) }
    }
}
