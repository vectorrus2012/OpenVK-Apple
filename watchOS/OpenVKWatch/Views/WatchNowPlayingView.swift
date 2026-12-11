// OpenVK for Apple Watch
// Файл: WatchNowPlayingView.swift
// Назначение: полноэкранный плеер с перемоткой, очередью, Crown и AirPods.

import SwiftUI

struct WatchNowPlayingView: View {
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    @State private var displayedTime: TimeInterval = 0
    @State private var isSeeking = false
    @State private var crownVolume: Double = 1
    @FocusState private var crownFocused: Bool

    var body: some View {
        Group {
            if let audio = audioPlayer.currentAudio {
                VStack(spacing: 5) {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(Color.openVKBlue)

                    Text(audio.title ?? audio.displayTitle)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if let artist = audio.artist, !artist.isEmpty {
                        Text(artist)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Slider(
                        value: Binding(
                            get: { displayedTime },
                            set: { displayedTime = $0 }
                        ),
                        in: 0...max(audioPlayer.duration, 1),
                        onEditingChanged: { editing in
                            isSeeking = editing
                            if !editing { audioPlayer.seek(to: displayedTime) }
                        }
                    )
                    .tint(.openVKBlue)

                    HStack {
                        Text(Self.time(displayedTime))
                        Spacer()
                        Text("−\(Self.time(max(audioPlayer.duration - displayedTime, 0)))")
                    }
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)

                    HStack(spacing: 14) {
                        Button { audioPlayer.playPrevious() } label: {
                            Image(systemName: "backward.end.fill")
                        }
                        .disabled(!audioPlayer.canPlayPrevious)

                        Button { audioPlayer.toggleCurrent() } label: {
                            Image(systemName: audioPlayer.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.title)
                        }
                        .disabled(audioPlayer.isPreparingRoute)

                        Button { audioPlayer.playNext() } label: {
                            Image(systemName: "forward.end.fill")
                        }
                        .disabled(!audioPlayer.canPlayNext)
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 22) {
                        Button { audioPlayer.skip(by: -15) } label: {
                            Label("15", systemImage: "gobackward.15")
                                .labelStyle(.iconOnly)
                        }
                        Button { audioPlayer.skip(by: 15) } label: {
                            Label("15", systemImage: "goforward.15")
                                .labelStyle(.iconOnly)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption)

                    HStack(spacing: 5) {
                        Image(systemName: crownVolume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        ProgressView(value: crownVolume)
                            .tint(.openVKBlue)
                        Text("\(Int((crownVolume * 100).rounded()))%")
                            .font(.system(size: 9, design: .monospaced))
                    }
                    .accessibilityLabel("Громкость OpenVK \(Int(crownVolume * 100)) процентов")

                    Button {
                        Task { await audioPlayer.retryAudioRoute() }
                    } label: {
                        Label(
                            audioPlayer.routeName,
                            systemImage: audioPlayer.hasBluetoothRoute
                                ? "airpodspro"
                                : "headphones"
                        )
                        .font(.system(size: 9))
                        .lineLimit(1)
                    }
                    .buttonStyle(.plain)

                    if audioPlayer.isPreparingRoute {
                        ProgressView("Выбор наушников…")
                            .font(.caption2)
                    }
                }
                .focusable()
                .focused($crownFocused)
                .digitalCrownRotation(
                    $crownVolume,
                    from: 0,
                    through: 1,
                    by: 0.02,
                    sensitivity: .medium,
                    isContinuous: false,
                    isHapticFeedbackEnabled: true
                )
                .onChange(of: crownVolume) { _, value in
                    audioPlayer.setVolume(value)
                }
                .onChange(of: audioPlayer.volume) { _, value in
                    if abs(crownVolume - value) > 0.001 { crownVolume = value }
                }
                .onChange(of: audioPlayer.currentTime) { _, value in
                    if !isSeeking { displayedTime = value }
                }
                .onChange(of: isSeeking) { _, value in
                    if !value { crownFocused = true }
                }
                .onAppear {
                    crownVolume = audioPlayer.volume
                    displayedTime = audioPlayer.currentTime
                    crownFocused = true
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "music.note.slash")
                    Text("Ничего не воспроизводится")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Сейчас играет")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func time(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let value = Int(seconds.rounded(.down))
        if value >= 3_600 {
            return String(format: "%d:%02d:%02d", value / 3_600, (value / 60) % 60, value % 60)
        }
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
