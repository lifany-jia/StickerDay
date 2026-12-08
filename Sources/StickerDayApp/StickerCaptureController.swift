#if os(iOS)
import SwiftUI
import Combine
@preconcurrency import AVFoundation
import UIKit

/// Capture-session state stays on captureQueue; published UI state changes on main.
final class StickerCaptureController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    @Published private(set) var isReady = false
    @Published private(set) var isCapturing = false
    // A photo is a one-shot event, not replayable view state. Never clear an
    // @Published value from its own willSet notification (the outer write wins).
    let photos = PassthroughSubject<Data, Never>()
    @Published private(set) var errorMessage: String?
    private let captureQueue = DispatchQueue(label: "StickerDay.camera", qos: .userInitiated)
    private let output = AVCapturePhotoOutput()
    private var configured = false
    private var captureInFlight = false

    func start() {
        captureQueue.async { [self] in
            do {
                if !configured {
                    session.beginConfiguration()
                    defer { session.commitConfiguration() }
                    session.sessionPreset = .photo
                    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                        throw CaptureError.noCamera
                    }
                    let input = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(input), session.canAddOutput(output) else { throw CaptureError.noCamera }
                    session.addInput(input)
                    session.addOutput(output)
                    configured = true
                }
                if !session.isRunning { session.startRunning() }
                let ready = session.isRunning
                DispatchQueue.main.async { [self] in
                    isReady = ready
                    errorMessage = ready ? nil : "相机未能启动，请重试或使用左下角的相册。"
                }
            } catch {
                DispatchQueue.main.async { [self] in
                    isReady = false
                    errorMessage = "相机暂时不可用，你仍然可以从左下角选择相册照片。"
                }
            }
        }
    }

    func stop() {
        captureQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
            DispatchQueue.main.async { [self] in isReady = false }
        }
    }

    func capture(rotationAngle: CGFloat) {
        isCapturing = true
        captureQueue.async { [self] in
            guard session.isRunning, !captureInFlight else {
                DispatchQueue.main.async { [self] in isCapturing = false }
                return
            }
            captureInFlight = true
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(rotationAngle) {
                connection.videoRotationAngle = rotationAngle
            }
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        DispatchQueue.main.async { [self] in
            if let data { photos.send(data) }
            else { errorMessage = "照片未能读取，请重新拍摄。" }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        captureQueue.async { [self] in captureInFlight = false }
        DispatchQueue.main.async { [self] in
            isCapturing = false
            if error != nil { errorMessage = "拍摄未完成，请重试或选择相册照片。" }
        }
    }

    private enum CaptureError: Error { case noCamera }
}

struct StickerCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) { uiView.setNeedsLayout() }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            let angle = stickerCameraRotation(window?.windowScene?.interfaceOrientation ?? .portrait)
            if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }
}

func stickerCameraRotation(_ orientation: UIInterfaceOrientation) -> CGFloat {
    switch orientation {
    case .landscapeLeft: return 0
    case .landscapeRight: return 180
    case .portraitUpsideDown: return 270
    default: return 90
    }
}
#endif
