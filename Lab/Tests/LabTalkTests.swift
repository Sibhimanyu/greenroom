import XCTest

final class LabTalkTests: XCTestCase {
    private final class Mic: LabTalkMicSource {
        var onBlock: (([Float], Double) -> Void)?
        var onProblem: ((String) -> Void)?
        var open = false
        func begin() { open = true }
        func end() { open = false }
        /// `n` blocks of 10 ms of a 440 Hz tone, as the microphone would deliver them.
        func speak(_ n: Int) {
            for i in 0..<n {
                onBlock?((0..<480).map { Float(0.5 * sin(2 * Double.pi * 440 * Double(i * 480 + $0) / 48_000)) }, Double(i) * 0.01)
            }
        }
    }

    private final class Connection: LabAgentConnection {
        let deviceID = "d"
        var commands: [LabHostCommand] = []
        func connect(sink: LabMediaSink) {}
        func disconnect() {}
        func send(_ command: LabHostCommand) { commands.append(command) }
        var packets: [Data] { commands.compactMap { if case .talkAudio(let p) = $0 { return p } else { return nil } } }
    }

    func testTalkingSendsSoundToEveryDeviceTalkedToBetweenOnAndOff() throws {
        let mic = Mic(), a = Connection(), b = Connection()
        let sender = LabTalkSender(mic: mic, encoder: LabOpusTalkEncoder())
        var recorded = 0
        sender.onVoice = { samples, _ in recorded += samples.count }
        mic.speak(4)
        XCTAssertTrue(a.commands.isEmpty, "nothing is sent before the press")

        sender.begin(to: [a, b])
        XCTAssertTrue(mic.open)
        mic.speak(20)
        sender.end()
        XCTAssertFalse(mic.open)
        mic.speak(4)      // the microphone lingers after the release

        XCTAssertEqual(a.commands.first, .talk(on: true))
        XCTAssertEqual(a.commands.last, .talk(on: false), "no audio after the release")
        XCTAssertGreaterThanOrEqual(a.packets.count, 9)
        XCTAssertEqual(a.packets, b.packets)
        XCTAssertEqual(recorded, 28 * 480)

        let decoder = try XCTUnwrap(OpusPacketDecoder(channels: 1))
        let heard = a.packets.flatMap { decoder.decode($0) }
        XCTAssertGreaterThan((heard.reduce(Float(0)) { $0 + $1 * $1 } / Float(heard.count)).squareRoot(), 0.25, "the tester gets sound, not silence")
    }
}
