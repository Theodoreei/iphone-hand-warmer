import Combine
import SwiftUI

struct ContentView: View {
    @StateObject private var heater = Heater()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            LinearGradient(
                colors: heater.isRunning ? [.red, .orange] : [Color(white: 0.12), Color(white: 0.05)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.6), value: heater.isRunning)

            VStack(spacing: 24) {
                Spacer()

                Image(systemName: heater.isRunning ? "flame.fill" : "flame")
                    .font(.system(size: 120))
                    .foregroundStyle(heater.isRunning ? .yellow : .gray)
                    .symbolEffect(.pulse, isActive: heater.isRunning)

                Text(heater.isRunning ? "Warming…" : "Hand Warmer")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)

                Label(thermalText, systemImage: "thermometer.medium")
                    .font(.headline)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(thermalColor.opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)

                if heater.autoStopped {
                    Text("Stopped automatically: the phone got too hot.\nLet it cool down a bit.")
                        .font(.footnote).multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                }

                Picker("Intensity", selection: $heater.level) {
                    ForEach(Heater.Level.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 32)

                Text(heater.level.detail)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))

                Spacer()

                Button { heater.toggle() } label: {
                    Text(heater.isRunning ? "Stop" : "Start")
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                }
                .buttonStyle(.borderedProminent)
                .tint(heater.isRunning ? .black : .orange)
                .padding(.horizontal, 32)

                Text("Keep the app open. iOS pauses it in the background.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.bottom, 12)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { heater.stop() }  // iOS forbids GPU work in the background
        }
        .onReceive(
            NotificationCenter.default
                .publisher(for: ProcessInfo.thermalStateDidChangeNotification)
                .receive(on: RunLoop.main)
        ) { _ in heater.refreshThermalState() }
    }

    private var thermalText: String {
        switch heater.thermalState {
        case .nominal: "Cool"
        case .fair: "Warm"
        case .serious: "Hot"
        case .critical: "Too hot"
        @unknown default: "Unknown"
        }
    }

    private var thermalColor: Color {
        switch heater.thermalState {
        case .nominal: .blue
        case .fair: .green
        case .serious: .orange
        case .critical: .red
        @unknown default: .gray
        }
    }
}

#Preview { ContentView() }
