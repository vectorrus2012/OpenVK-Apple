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
                VStack(spacing: 2) {
                    Text(audio.title ?? audio.displayTitle)
                        .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.78)
                    if let artist = audio.artist, !artist.isEmpty {
                        Text(artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }

                    // Касание или перетаскивание задаёт позицию. Кнопки работают
                    // независимо от фокуса ползунка и цифровой коронки.
                    GeometryReader { proxy in
                        let width = max(proxy.size.width, 1)
                        let duration = max(audioPlayer.duration, 1)
                        ProgressView(value: min(displayedTime, duration), total: duration)
                            .progressViewStyle(.linear)
                            .tint(.openVKBlue)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { drag in
                                    isSeeking = true
                                    displayedTime = min(max(drag.location.x / width, 0), 1) * duration
                                }
                                .onEnded { _ in
                                    audioPlayer.seek(to: displayedTime)
                                    isSeeking = false
                                })
                    }
                    .frame(height: 17)
                    .disabled(audioPlayer.duration <= 0)

                    HStack {
                        Text(Self.time(displayedTime))
                        Spacer()
                        Text("−\(Self.time(max(audioPlayer.duration - displayedTime, 0)))")
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)

                    HStack(spacing: 0) {
                        Button { audioPlayer.playPrevious() } label: {
                            Image(systemName: "backward.end.fill").frame(maxWidth: .infinity)
                        }.disabled(!audioPlayer.canPlayPrevious)
                        Button { audioPlayer.skip(by: -15) } label: {
                            Image(systemName: "gobackward.15").frame(maxWidth: .infinity)
                        }.accessibilityLabel("Назад на 15 секунд")
                        Button { audioPlayer.toggleCurrent() } label: {
                            Image(systemName: audioPlayer.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.title2).frame(maxWidth: .infinity)
                        }
                        Button { audioPlayer.skip(by: 15) } label: {
                            Image(systemName: "goforward.15").frame(maxWidth: .infinity)
                        }.accessibilityLabel("Вперёд на 15 секунд")
                        Button { audioPlayer.playNext() } label: {
                            Image(systemName: "forward.end.fill").frame(maxWidth: .infinity)
                        }.disabled(!audioPlayer.canPlayNext)
                    }
                    .font(.body)
                    .frame(minHeight: 32)
                    .buttonStyle(.plain)
                    .disabled(audioPlayer.isPreparingRoute)

                    HStack(spacing: 2) {
                        volumeButton("minus", delta: -0.1)
                        Image(systemName: crownVolume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        Text("\(Int((crownVolume * 100).rounded()))%")
                            .monospacedDigit().frame(minWidth: 34)
                        volumeButton("plus", delta: 0.1)
                    }
                    .font(.caption)
                    Button {
                        Task { await audioPlayer.retryAudioRoute() }
                    } label: {
                        Label(audioPlayer.isPreparingRoute ? "Выбор наушников…" : audioPlayer.routeName,
                              systemImage: audioPlayer.hasBluetoothRoute ? "airpodspro" : "headphones")
                            .font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .disabled(audioPlayer.isPreparingRoute)
                    .buttonStyle(.plain)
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
                    if abs(audioPlayer.volume - value) > 0.001 { audioPlayer.setVolume(value) }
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
                .onChange(of: audio.offlineCacheKey) { _, _ in
                    isSeeking = false
                    displayedTime = audioPlayer.currentTime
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
        // На 40 мм строка системного заголовка вплотную примыкала к названию трека.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func volumeButton(_ icon: String, delta: Double) -> some View {
        Button {
            let value = min(max((audioPlayer.volume + delta) * 100, 0), 100).rounded() / 100
            audioPlayer.setVolume(value)
            crownVolume = value
            crownFocused = true
        } label: {
            Image(systemName: icon)
                .frame(width: 36, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(delta > 0 ? crownVolume >= 1 : crownVolume <= 0)
        .accessibilityLabel(delta > 0 ? "Громче" : "Тише")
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
