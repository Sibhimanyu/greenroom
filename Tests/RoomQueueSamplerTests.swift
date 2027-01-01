import XCTest

final class RoomQueueSamplerTests: XCTestCase {
    func testALabelKeepsItsCodeNameAndNothingThatCouldBeSomebodys() {
        XCTAssertEqual(RoomQueueName.clean("greenroom.stage.compositor"), "greenroom.stage.compositor")
        XCTAssertEqual(RoomQueueName.clean("NSOperationQueue 0x6000021f0000 (QOS: UNSPECIFIED)"), "NSOperationQueue")
        XCTAssertEqual(RoomQueueName.clean("com.apple.audio.device.00-1A-2B-3C-4D-5E:input"), "com.apple.audio.device")
        XCTAssertEqual(RoomQueueName.clean("com.apple.x.6F9619FF-8B86-D011-B42D-00C04FC964FF.work"), "com.apple.x.work")
        XCTAssertEqual(RoomQueueName.clean("com.apple.coremedia.sharedRootQueue.47"), "com.apple.coremedia.sharedRootQueue.47")
        XCTAssertEqual(RoomQueueName.clean("com.apple.device.Ravi\u{2019}s AirPods"), "com.apple.device.Ravi")
        XCTAssertNil(RoomQueueName.clean(""))
        XCTAssertNil(RoomQueueName.clean("/Users/somebody/file"))
    }

    func testAPoolThreadsTimeGoesToTheQueuesItWasSeenRunning() {
        var cost = RoomThreadCost()
        var used = [RoomThreadCost.Used(thread: 1, name: "main", seconds: 0), .init(thread: 2, name: "system", seconds: 0),
                    .init(thread: 3, name: "meeting client (util)", seconds: 0), .init(thread: 4, name: "system", seconds: 0)]
        XCTAssertNil(cost.line(at: 0, read: { used }, queues: { [2: ["before.the.first.look": 1]] }))
        XCTAssertNil(cost.line(at: 30, read: { used }, queues: { XCTFail("not taken between two looks"); return [:] }))
        used[1].seconds = 24
        used[2].seconds = 6
        used[3].seconds = 3
        XCTAssertEqual(cost.line(at: 60, read: { used },
                                 queues: { [2: ["greenroom.stage": 3, "com.apple.video": 1], 3: ["zoom.own": 5]] }),
                       "CPU: 55% of one processor over 60 s: greenroom.stage 30%, com.apple.video 10%, meeting client (util) 10%, system 5%")
    }

    func testSamplesAddUpAndAreTakenOnce() {
        var tally = RoomQueueTally()
        tally.add(thread: 7, queue: "a")
        tally.add(thread: 7, queue: "a")
        tally.add(thread: 7, queue: "b")
        XCTAssertEqual(tally.take(), [7: ["a": 2, "b": 1]])
        XCTAssertEqual(tally.take(), [:])
    }

    func testItSamplesOnlyWhileTheAppIsBusy() {
        XCTAssertFalse(RoomThreadSampler.busy(cpu: 0.2, over: 2))
        XCTAssertTrue(RoomThreadSampler.busy(cpu: 0.8, over: 2))
        XCTAssertFalse(RoomThreadSampler.busy(cpu: 1, over: 0))
    }

    func testTheQueueARunningThreadIsOnIsRead() {
        let queue = DispatchQueue(label: "greenroom.test.sampled")
        let up = DispatchSemaphore(value: 0)
        var port: thread_act_t = 0
        var stop = false
        let lock = NSLock()
        queue.async {
            port = pthread_mach_thread_np(pthread_self())
            up.signal()
            while !lock.withLock({ stop }) {}
        }
        up.wait()
        XCTAssertEqual(RoomQueueName.of(port), "greenroom.test.sampled")
        lock.withLock { stop = true }
    }

    func testAnAudioThreadIsNamedAfterWhoRunsIt() {
        let main = "/A/Rooms.app/Contents/MacOS/Rooms"
        let hal = "/System/Library/Frameworks/CoreAudio.framework/CoreAudio"
        func owner(_ images: [String]) -> String? { RoomAudioOwner.name(images: images, main: main) }
        XCTAssertEqual(owner([hal, "/A/Rooms.app/Contents/Frameworks/util.framework/Versions/A/util"]), "meeting client")
        XCTAssertEqual(owner([hal, "/A/Rooms.app/Contents/Frameworks/WebRTC.framework/WebRTC"]), "WebRTC")
        XCTAssertEqual(owner(["/System/Library/PrivateFrameworks/AudioDSP.framework/libVoiceProcessing.dylib",
                              "/System/Library/Frameworks/AVFAudio.framework/AVFAudio", hal]), "echo cleaning")
        XCTAssertEqual(owner([hal, "/System/Library/PrivateFrameworks/AVFCapture.framework/AVFCapture"]), "plain microphone")
        XCTAssertEqual(owner([hal, "/System/Library/Frameworks/AVFAudio.framework/AVFAudio"]), "audio engine")
        XCTAssertEqual(owner([hal, main]), "ours")
        XCTAssertNil(owner(["/usr/lib/system/libsystem_kernel.dylib", hal]), "waiting: nobody\u{2019}s to be seen")
    }
}
