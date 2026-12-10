//
//  CameraCheckPanel.swift
//  Lectern
//
//  A live picture in the main window, for checking framing and light before Record.
//

import AppKit
import CoreImage
import SwiftUI

struct CameraCheckPanel: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var controller: RecordingController
    @ObservedObject var cameraManager: CameraManager
    @State private var image: NSImage?

    private static let imageContext = CIContext()

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        picture
            .frame(width: 288, height: 162)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .topTrailing) {
                closeButton
            }
            .padding(8)
            .background {
                // The shadow belongs to the panel alone, not to the controls on it.
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .task {
                await showFrames()
            }
    }

    private var closeButton: some View {
        Button {
            controller.stopCameraCheck()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.black.opacity(0.55), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(6)
        .help(t("Close the camera preview"))
        .accessibilityLabel(t("Close the camera preview"))
    }

    @ViewBuilder
    private var picture: some View {
        if let problem = controller.cameraCheckProblem {
            VStack(spacing: 8) {
                Text(problem)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                if !controller.permissionsManager.cameraAuthorized {
                    Button(t("Open System Settings")) {
                        controller.openCameraPrivacySettings()
                    }
                    .controlSize(.small)
                    .environment(\.colorScheme, .dark)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let image {
            // The whole frame, mirrored like the self view.
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
        } else {
            ProgressView()
                .controlSize(.small)
                .environment(\.colorScheme, .dark)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @MainActor
    private func showFrames() async {
        while !Task.isCancelled {
            if cameraManager.isCapturing, let pixelBuffer = cameraManager.getCurrentFrame() {
                let frame = CameraFrameProcessor.mirroredVisibleImage(from: pixelBuffer)
                if let cgImage = Self.imageContext.createCGImage(frame.image, from: frame.extent) {
                    image = NSImage(cgImage: cgImage, size: frame.extent.size)
                }
            } else {
                image = nil
            }
            try? await Task.sleep(nanoseconds: 66_000_000)
        }
    }
}
