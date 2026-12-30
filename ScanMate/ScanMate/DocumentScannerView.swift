import AVFoundation
import SwiftUI
import UIKit

struct DocumentScannerView: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onScan: (ProcessedScan) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> CameraScannerViewController {
        let controller = CameraScannerViewController()
        controller.onScan = { result in
            onScan(result)
            isPresented = false
        }
        controller.onError = onError
        controller.onClose = { isPresented = false }
        return controller
    }

    func updateUIViewController(_ controller: CameraScannerViewController, context: Context) {
        controller.onScan = { result in
            onScan(result)
            isPresented = false
        }
        controller.onError = onError
        controller.onClose = { isPresented = false }
    }
}

final class CameraScannerViewController: UIViewController, AVCapturePhotoCaptureDelegate {
    var onScan: ((ProcessedScan) -> Void)?
    var onError: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "ScanMate.camera-session")
    private let previewLayer = AVCaptureVideoPreviewLayer()
    private let statusLabel = UILabel()
    private let captureButton = UIButton(type: .custom)
    private let processingOverlay = UIView()
    private let processingLabel = UILabel()
    private var isConfigured = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureInterface()
        requestCameraAccess()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = view.bounds
        if let connection = previewLayer.connection,
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [session] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private func configureInterface() {
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)

        let closeButton = UIButton(type: .system)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(UIImage(systemName: "xmark"), for: .normal)
        closeButton.tintColor = .white
        closeButton.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        closeButton.layer.cornerRadius = 22
        closeButton.addTarget(self, action: #selector(closeScanner), for: .touchUpInside)
        view.addSubview(closeButton)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "扫描文件"
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.text = "将文件放入取景框，尽量拍全并保持平整"
        statusLabel.font = .systemFont(ofSize: 14, weight: .medium)
        statusLabel.textColor = .white
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        view.addSubview(statusLabel)

        captureButton.translatesAutoresizingMaskIntoConstraints = false
        captureButton.backgroundColor = .white
        captureButton.layer.cornerRadius = 37
        captureButton.layer.borderWidth = 5
        captureButton.layer.borderColor = UIColor.white.withAlphaComponent(0.55).cgColor
        captureButton.layer.shadowColor = UIColor.black.cgColor
        captureButton.layer.shadowOpacity = 0.25
        captureButton.layer.shadowRadius = 8
        captureButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        captureButton.addTarget(self, action: #selector(capturePhoto), for: .touchUpInside)
        view.addSubview(captureButton)

        processingOverlay.translatesAutoresizingMaskIntoConstraints = false
        processingOverlay.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        processingOverlay.isHidden = true
        view.addSubview(processingOverlay)

        let activityIndicator = UIActivityIndicatorView(style: .large)
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        activityIndicator.color = .white
        activityIndicator.startAnimating()
        processingOverlay.addSubview(activityIndicator)

        processingLabel.translatesAutoresizingMaskIntoConstraints = false
        processingLabel.text = "正在校正页面并识别文字…"
        processingLabel.textColor = .white
        processingLabel.font = .systemFont(ofSize: 16, weight: .medium)
        processingOverlay.addSubview(processingLabel)

        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 18),
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),
            titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            statusLabel.bottomAnchor.constraint(equalTo: captureButton.topAnchor, constant: -24),
            captureButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            captureButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -32),
            captureButton.widthAnchor.constraint(equalToConstant: 74),
            captureButton.heightAnchor.constraint(equalToConstant: 74),
            processingOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            processingOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            processingOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            processingOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            activityIndicator.centerXAnchor.constraint(equalTo: processingOverlay.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: processingOverlay.centerYAnchor, constant: -16),
            processingLabel.centerXAnchor.constraint(equalTo: processingOverlay.centerXAnchor),
            processingLabel.topAnchor.constraint(equalTo: activityIndicator.bottomAnchor, constant: 18)
        ])
    }

    private func requestCameraAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.configureSession()
                } else {
                    self.showCameraAccessError()
                }
            }
        case .denied, .restricted:
            showCameraAccessError()
        @unknown default:
            showCameraAccessError()
        }
    }

    private func configureSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.configureCaptureSession()
                self.session.startRunning()
                DispatchQueue.main.async {
                    self.previewLayer.session = self.session
                    self.isConfigured = true
                }
            } catch {
                DispatchQueue.main.async {
                    self.statusLabel.text = error.localizedDescription
                    self.onError?(error.localizedDescription)
                }
            }
        }
    }

    private func configureCaptureSession() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CameraError.unavailable
        }
        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input), session.canAddOutput(photoOutput) else {
            throw CameraError.configurationFailed
        }
        session.addInput(input)
        session.addOutput(photoOutput)
        if let dimensions = camera.activeFormat.supportedMaxPhotoDimensions.max(by: {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        }) {
            photoOutput.maxPhotoDimensions = dimensions
        }
    }

    @objc private func closeScanner() {
        onClose?()
    }

    @objc private func capturePhoto() {
        guard isConfigured else {
            statusLabel.text = "相机正在启动，请稍候再拍。"
            return
        }
        captureButton.isEnabled = false
        processingOverlay.isHidden = false

        let settings = AVCapturePhotoSettings()
        if let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           camera.hasFlash {
            settings.flashMode = .auto
        }
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if let error {
            finishWithError(error.localizedDescription)
            return
        }
        guard let photoData = photo.fileDataRepresentation() else {
            finishWithError("无法读取拍摄内容，请重试。")
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let result = try DocumentScanProcessor.process(photoData: photoData)
                DispatchQueue.main.async {
                    self?.onScan?(result)
                }
            } catch {
                self?.finishWithError(error.localizedDescription)
            }
        }
    }

    private func finishWithError(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.processingOverlay.isHidden = true
            self.captureButton.isEnabled = true
            self.statusLabel.text = message
            self.onError?(message)
        }
    }

    private func showCameraAccessError() {
        DispatchQueue.main.async { [weak self] in
            let message = "请在“设置”中允许“文件扫描”访问相机，然后重试。"
            self?.statusLabel.text = message
            self?.onError?(message)
        }
    }

    private enum CameraError: LocalizedError {
        case unavailable
        case configurationFailed

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "未找到可用的后置摄像头。"
            case .configurationFailed:
                "相机启动失败，请稍后重试。"
            }
        }
    }
}
