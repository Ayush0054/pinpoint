import SwiftUI

@main
@MainActor
struct PinpointApp: App {
    @StateObject private var model = PointingModel(camera: LocalCamera(), outputs: [Marker()])

    var body: some Scene {
        MenuBarExtra {
            if model.phase.active {
                Button("Stop Pointing") { model.stop() }
                if model.hasMark {
                    Button("Clear Mark") { model.clearMark() }
                }
                Divider()
                Text("Aiming with \(model.mode.rawValue)")
                switch model.phase {
                case .calibrating:
                    Text("Keep still and look at each numbered dot.")
                case .starting:
                    Text("Waiting for camera access…")
                case .waiting where model.mode == .eyes:
                    Text("Face the camera with both eyes visible.")
                case .waiting where model.mode == .body:
                    Text("Keep both shoulders in view.")
                default:
                    Text("Spread your thumb and index finger, then pinch.")
                }
                Text("Marks last 8 seconds or until the next pinch.")
            } else {
                if case .failed(let reason) = model.phase {
                    Text(reason)
                    Divider()
                }
                Button("Start Pointing") { model.start() }
                Picker("Aim with", selection: $model.mode) {
                    ForEach(AimMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                Text(model.mode.hint)
                Text("Pinch to mark. Camera stays on until stopped.")
            }
            Divider()
            Button("Quit Pinpoint") {
                model.stop()
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        } label: {
            Text(model.phase.title)
        }
        .menuBarExtraStyle(.menu)
    }
}
