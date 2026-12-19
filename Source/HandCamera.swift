import AVFoundation
import CoreGraphics
import Foundation
import Vision

struct CameraFeed {
    let events: AsyncStream<CameraEvent>
    let stop: () -> Void
}

protocol InputCamera {
    func requestAccess() async -> Bool
    func open(for mode: AimMode) -> CameraFeed
}

struct LocalCamera: InputCamera {
    func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    func open(for mode: AimMode) -> CameraFeed {
        let (events, continuation) = AsyncStream<CameraEvent>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let capture = Capture(mode: mode)
        capture.start(continuation)
        return CameraFeed(events: events) {
            continuation.finish()
            capture.stop()
        }
    }
}

/// The serial queue owns the session and Vision requests. Coalesce raw readings
/// here, before gesture recognition, so a new frame cannot erase a confirmed mark.
private final class Capture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    // Start and stop sessions in order, including rapid stop/start cycles.
    private static let sessionQueue = DispatchQueue(label: "pinpoint.capture", qos: .userInitiated)
    private let queue = Capture.sessionQueue
    private let mode: AimMode
    private let session = AVCaptureSession()
    private lazy var measurements = VisionMeasurements(mode: mode)
    private var stream: AsyncStream<CameraEvent>.Continuation?
    private var observers: [NSObjectProtocol] = []
    init(mode: AimMode) {
        self.mode = mode
        super.init()
    }

    func start(_ continuation: AsyncStream<CameraEvent>.Continuation) {
        queue.async { [self] in
            stream = continuation
            guard let camera = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(input) else {
                finish(.failure("No camera available. Check your camera and try again."))
                return
            }
            session.addInput(input)
            if mode == .eyes && session.canSetSessionPreset(.hd1280x720) {
                session.sessionPreset = .hd1280x720
            } else if session.canSetSessionPreset(.vga640x480) {
                session.sessionPreset = .vga640x480
            }

            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else {
                finish(.failure("This camera could not provide video."))
                return
            }
            session.addOutput(output)
            for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                let observer = NotificationCenter.default.addObserver(
                    forName: name, object: session, queue: nil
                ) { [weak self] _ in
                    self?.queue.async { [weak self] in
                        self?.finish(.failure("Camera interrupted. Start pointing again."))
                    }
                }
                observers.append(observer)
            }
            session.startRunning()
            if !session.isRunning { finish(.failure("Could not start the camera.")) }
        }
    }

    func stop() {
        queue.async { [self] in
            stream = nil
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers.removeAll()
            session.stopRunning()
        }
    }

    private func finish(_ event: CameraEvent) {
        stream?.yield(event)
        stream?.finish()
        stream = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard stream != nil, let frame = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        do {
            let reading = try measurements.read(frame, mirrored: connection.isVideoMirrored)
            stream?.yield(.frame(reading))
        } catch {
            finish(.failure("Vision could not process the camera image."))
        }
    }
}

/// Runs only the selected Vision requests, together on one camera frame.
final class VisionMeasurements {
    private let request = VNDetectHumanHandPoseRequest()
    private let face: VNDetectFaceLandmarksRequest?
    private let body: VNDetectHumanBodyPoseRequest?
    private let requests: [VNRequest]

    init(mode: AimMode) {
        request.maximumHandCount = 1
        face = mode == .eyes ? VNDetectFaceLandmarksRequest() : nil
        body = mode == .body ? VNDetectHumanBodyPoseRequest() : nil
        let selected: [VNRequest?] = [request, face, body]
        requests = selected.compactMap { $0 }
    }

    func read(_ frame: CVPixelBuffer, mirrored: Bool) throws -> InputFrame {
        let handler = VNImageRequestHandler(cvPixelBuffer: frame, orientation: .up, options: [:])
        try handler.perform(requests)
        let size = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
        var reading = InputFrame()
        if let hand = request.results?.first,
           let finger = try? hand.recognizedPoint(.indexTip),
           let thumb = try? hand.recognizedPoint(.thumbTip),
           let wrist = try? hand.recognizedPoint(.wrist),
           let knuckle = try? hand.recognizedPoint(.middleMCP),
           [finger, thumb, wrist, knuckle].allSatisfy({ $0.confidence >= 0.4 }) {
            func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
                hypot((a.x - b.x) * size.width, (a.y - b.y) * size.height)
            }
            let palm = distance(wrist.location, knuckle.location)
            if palm > size.height * 0.055 {
                var tip = finger.location
                if !mirrored { tip.x = 1 - tip.x }
                reading.fingertip = tip
                reading.gap = distance(finger.location, thumb.location) / palm
            }
        }
        if let faces = face?.results, faces.count == 1,
           let landmarks = faces.first?.landmarks {
            func offset(_ eye: VNFaceLandmarkRegion2D?, _ pupil: VNFaceLandmarkRegion2D?) -> CGPoint? {
                PupilGeometry.offset(eye: eye?.pointsInImage(imageSize: size) ?? [],
                                     pupil: pupil?.pointsInImage(imageSize: size).first)
            }
            reading.pupils = PupilGeometry.combine(offset(landmarks.leftEye, landmarks.leftPupil),
                                                   offset(landmarks.rightEye, landmarks.rightPupil))
        }
        if let poses = body?.results, poses.count == 1, let pose = poses.first,
           let left = try? pose.recognizedPoint(.leftShoulder),
           let right = try? pose.recognizedPoint(.rightShoulder),
           min(left.confidence, right.confidence) >= 0.45 {
            let x = (left.location.x + right.location.x) / 2
            reading.shoulders = CGPoint(x: mirrored ? x : 1 - x, y: (left.location.y + right.location.y) / 2)
        }
        return reading
    }
}
