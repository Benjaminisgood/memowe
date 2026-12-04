import AVFoundation
import Flutter
import UIKit

final class PlaceVoiceAudio: NSObject, AVAudioPlayerDelegate, AVAudioRecorderDelegate {
  private let session = AVAudioSession.sharedInstance()
  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("memowe-place-voice", isDirectory: true)
  private var owner: String?
  private var permissionRequest: UUID?
  private var pendingStart: FlutterResult?
  private var recorder: AVAudioRecorder?
  private var recordingFile: URL?
  private var player: AVAudioPlayer?
  private var playback: FlutterResult?
  private var sessionActive = false

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    // A terminated process may leave an unfinished recording in its private cache.
    try? FileManager.default.removeItem(at: directory)
    let channel = FlutterMethodChannel(name: "memowe/place-voice", binaryMessenger: messenger)
    channel.setMethodCallHandler { [self] call, result in handle(call, result: result) }
    NotificationCenter.default.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: session)
  }

  private func error(_ message: String) -> FlutterError {
    FlutterError(code: "place_voice", message: message, details: nil)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any], let caller = args["owner"] as? String else {
      result(error("无法识别这段留声")); return
    }
    if call.method == "record" || call.method == "play" {
      reset()
      owner = caller
    } else if owner != caller {
      result(call.method == "finish" ? error("录音已结束，请重新录制") : nil)
      return
    }

    switch call.method {
    case "record":
      let request = UUID()
      permissionRequest = request
      pendingStart = result
      let respond: (Bool) -> Void = { [weak self] granted in
        DispatchQueue.main.async {
          guard let self, self.permissionRequest == request, let start = self.pendingStart else { return }
          self.permissionRequest = nil
          self.pendingStart = nil
          guard granted else {
            start(self.error("需要麦克风权限，可以在系统设置中开启")); return
          }
          self.beginRecording(start)
        }
      }
      if #available(iOS 17, *) {
        AVAudioApplication.requestRecordPermission(completionHandler: respond)
      } else {
        session.requestRecordPermission(respond)
      }
    case "finish":
      guard let url = recordingFile else { result(error("没有可用的录音，请重新录制")); return }
      recorder?.delegate = nil
      recorder?.stop()
      defer { discardRecording() }
      guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= 2_000_000 else {
        result(error("录音未能保存，请重试")); return
      }
      result(FlutterStandardTypedData(bytes: data))
    case "cancel":
      discardRecording(); result(nil)
    case "play":
      guard let bytes = (args["audio"] as? FlutterStandardTypedData)?.data,
            !bytes.isEmpty, bytes.count <= 4 * 1024 * 1024 else {
        result(error("语音文件无效")); return
      }
      do {
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        sessionActive = true
        let item = try AVAudioPlayer(data: bytes)
        item.delegate = self
        guard item.play() else { throw NSError(domain: "place_voice", code: 1) }
        player = item
        playback = result
      } catch {
        stopPlayer()
        result(self.error("无法播放这段留声"))
      }
    case "stop": stopPlayer(); result(nil)
    case "dispose": reset(); result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func beginRecording(_ result: FlutterResult) {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let url = directory.appendingPathComponent(UUID().uuidString + ".m4a")
      recordingFile = url
      try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
      try session.setActive(true)
      sessionActive = true
      let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
        AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000,
      ]
      let item = try AVAudioRecorder(url: url, settings: settings)
      recorder = item
      item.delegate = self
      guard item.record(forDuration: 60) else { throw NSError(domain: "place_voice", code: 2) }
      result(nil)
    } catch {
      discardRecording()
      result(self.error("麦克风暂时无法录音，请重试"))
    }
  }

  func audioRecorderDidFinishRecording(_ item: AVAudioRecorder, successfully flag: Bool) {
    guard item === recorder else { return }
    recorder = nil
    if !flag { discardRecording() }
    deactivateIfIdle()
  }

  func audioRecorderEncodeErrorDidOccur(_ item: AVAudioRecorder, error: Error?) {
    if item === recorder { discardRecording() }
  }

  func audioPlayerDidFinishPlaying(_ item: AVAudioPlayer, successfully flag: Bool) {
    if item === player { stopPlayer(flag ? nil : error("留声播放中断")) }
  }

  func audioPlayerDecodeErrorDidOccur(_ item: AVAudioPlayer, error: Error?) {
    if item === player { stopPlayer(self.error("语音文件无法解码")) }
  }

  private func discardRecording() {
    permissionRequest = nil
    let pending = pendingStart
    pendingStart = nil
    pending?(error("录音已取消"))
    recorder?.delegate = nil
    recorder?.stop()
    recorder = nil
    if let file = recordingFile { try? FileManager.default.removeItem(at: file) }
    recordingFile = nil
    deactivateIfIdle()
  }

  private func stopPlayer(_ failure: FlutterError? = nil) {
    player?.delegate = nil
    player?.stop()
    player = nil
    let pending = playback
    playback = nil
    pending?(failure)
    deactivateIfIdle()
  }

  private func deactivateIfIdle() {
    if sessionActive && recorder == nil && player == nil {
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      sessionActive = false
    }
  }

  @objc private func background() { reset() }
  @objc private func interruption(_ notification: Notification) {
    guard let value = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          AVAudioSession.InterruptionType(rawValue: value) == .began else { return }
    DispatchQueue.main.async { [weak self] in self?.reset() }
  }
  private func reset() { discardRecording(); stopPlayer(); owner = nil }
}
