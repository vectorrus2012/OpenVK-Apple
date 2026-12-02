// OpenVK iOS 2.0
// Файл: AudioPlaybackManager.swift
// Назначение: единый аудиоплеер, очередь, repeat/shuffle/mute и полноэкранный плеер.

import Foundation
import AVFoundation
import Combine

/// Глобальный аудио-плеер приложения.
///
/// Важно: этот объект живёт на уровне `OpenVKiOSApp`, а не внутри ячейки поста.
/// Поэтому трек не останавливается, когда SwiftUI выгружает пост из `List` при прокрутке.
@MainActor
enum AudioRepeatMode: String {
    case none
    case all
    case one
}

final class AudioPlaybackManager: ObservableObject {
    @Published private(set) var currentAudio: OVKAudio?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var errorText: String?
    @Published private(set) var queue: [OVKAudio] = []
    @Published private(set) var currentIndex: Int?
    @Published private(set) var repeatMode: AudioRepeatMode = .none
    @Published private(set) var shuffleEnabled = false
    @Published private(set) var isMuted = false
    @Published private(set) var volume: Float = 0.65

    private var volumeBeforeMute: Float = 0.65

    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?

    var hasCurrentAudio: Bool { currentAudio != nil }

    /// Текст позиции для полноэкранного плеера: например, «3 из 42».
    /// Если очереди нет, показываем «1 из 1», как в старом VK-плеере.
    var queuePositionText: String {
        guard let currentIndex, !queue.isEmpty else { return hasCurrentAudio ? "1 из 1" : "0 из 0" }
        return "\(currentIndex + 1) из \(queue.count)"
    }

    /// Запускает трек. `preferredURL` используется для кэшированного файла, если он уже скачан.
    /// `queue` нужна полноэкранному плееру: одиночный тап по rewind/forward
    /// переключает предыдущий/следующий трек, а удержание перематывает текущий.
    func play(_ audio: OVKAudio, preferredURL: URL? = nil, queue: [OVKAudio]? = nil) {
        guard let url = preferredURL ?? audio.playbackURL else {
            errorText = "У этой аудиозаписи нет прямой ссылки для воспроизведения."
            return
        }

        if let queue { updateQueue(queue, currentAudio: audio) }

        if currentAudio?.stablePlaybackId == audio.stablePlaybackId {
            player?.volume = isMuted ? 0 : volume
        player?.play()
            isPlaying = true
            return
        }

        clearObservers()

        // Разрешаем нормальное воспроизведение аудио, в том числе при выключенном экране,
        // если система разрешит background audio из Info.plist.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)

        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        currentAudio = audio
        if queue == nil { updateQueueIfNeeded(for: audio) }
        currentTime = 0
        duration = Double(audio.duration ?? 0)
        errorText = nil
        isPlaying = true

        // Периодически обновляем позицию для мини-плеера и слайдера перемотки.
        timeObserver = player?.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = max(0, time.seconds.isFinite ? time.seconds : 0)
                let itemDuration = self.player?.currentItem?.duration.seconds ?? 0
                if itemDuration.isFinite, itemDuration > 0 {
                    self.duration = itemDuration
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.handleTrackEnd()
            }
        }

        player?.play()
    }

    func toggle(_ audio: OVKAudio, preferredURL: URL? = nil, queue: [OVKAudio]? = nil) {
        if currentAudio?.stablePlaybackId == audio.stablePlaybackId {
            if let queue { updateQueue(queue, currentAudio: audio) }
            togglePlayPause()
        } else {
            play(audio, preferredURL: preferredURL, queue: queue)
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    /// Перемотка аудио из мини-плеера или карточки трека.
    func seek(to seconds: Double) {
        let safeSeconds = max(0, min(seconds, duration > 0 ? duration : seconds))
        player?.seek(to: CMTime(seconds: safeSeconds, preferredTimescale: 600))
        currentTime = safeSeconds
    }

    /// Локальная громкость текущего AVPlayer. Это не системная громкость iPhone,
    /// но позволяет полноэкранному плееру иметь собственный слайдер громкости.
    func setVolume(_ volume: Float) {
        let normalized = min(max(volume, 0), 1)
        self.volume = normalized
        if normalized > 0 {
            volumeBeforeMute = normalized
            isMuted = false
        }
        player?.volume = isMuted ? 0 : normalized
    }

    /// Отключает/включает звук только у AVPlayer, не меняя системную громкость iOS.
    func toggleMute() {
        if isMuted {
            isMuted = false
            volume = volumeBeforeMute > 0 ? volumeBeforeMute : 0.65
            player?.volume = volume
        } else {
            volumeBeforeMute = volume > 0 ? volume : volumeBeforeMute
            isMuted = true
            player?.volume = 0
        }
    }

    /// Цикл режимов повтора: без повтора → вся очередь → один трек → без повтора.
    func cycleRepeatMode() {
        switch repeatMode {
        case .none: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .none
        }
    }

    /// Включает/выключает случайное воспроизведение. При включении текущий трек
    /// остаётся первым, а остальные элементы очереди перемешиваются.
    func toggleShuffle() {
        shuffleEnabled.toggle()
        guard let currentAudio, queue.count > 1 else { return }

        let remaining = queue.filter { $0.stablePlaybackId != currentAudio.stablePlaybackId }.shuffled()
        queue = [currentAudio] + remaining
        currentIndex = 0
    }


    /// Есть ли следующий трек в текущей очереди.
    var hasNextTrack: Bool {
        guard let currentIndex else { return false }
        return currentIndex + 1 < queue.count
    }

    /// Есть ли предыдущий трек в текущей очереди.
    var hasPreviousTrack: Bool {
        guard let currentIndex else { return false }
        return currentIndex > 0
    }

    /// Одиночное нажатие на кнопку «вперёд» в полноэкранном плеере.
    /// Если очереди нет, просто переходим в конец текущего трека.
    func playNext() {
        guard let currentIndex else {
            if duration > 0 { seek(to: duration) }
            return
        }

        if currentIndex + 1 < queue.count {
            play(queue[currentIndex + 1], queue: queue)
        } else if repeatMode == .all, let first = queue.first {
            play(first, queue: queue)
        } else if duration > 0 {
            seek(to: duration)
        }
    }

    /// Одиночное нажатие на кнопку «назад» в полноэкранном плеере.
    /// Если текущий трек проигрывается больше 3 секунд, сначала возвращаемся
    /// к началу — это привычное поведение музыкальных плееров.
    func playPrevious() {
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        guard let currentIndex, currentIndex > 0 else {
            seek(to: 0)
            return
        }
        play(queue[currentIndex - 1], queue: queue)
    }

    /// Удержание кнопок перемотки меняет позицию внутри текущего трека.
    func seekBy(_ delta: Double) {
        seek(to: currentTime + delta)
    }

    private func handleTrackEnd() {
        switch repeatMode {
        case .one:
            seek(to: 0)
            player?.play()
            isPlaying = true
        case .all where !hasNextTrack:
            if let first = queue.first { play(first, queue: queue) }
        default:
            if hasNextTrack {
                playNext()
            } else {
                isPlaying = false
                currentTime = 0
                player?.seek(to: .zero)
            }
        }
    }

    func stop() {
        player?.pause()
        player = nil
        currentAudio = nil
        currentTime = 0
        duration = 0
        isPlaying = false
        errorText = nil
        queue = []
        currentIndex = nil
        repeatMode = .none
        shuffleEnabled = false
        clearObservers()
    }

    func isCurrent(_ audio: OVKAudio) -> Bool {
        currentAudio?.stablePlaybackId == audio.stablePlaybackId
    }


    /// Обновляет очередь воспроизведения и индекс текущего трека.
    private func updateQueue(_ queue: [OVKAudio], currentAudio: OVKAudio) {
        self.queue = queue
        self.currentIndex = queue.firstIndex { $0.stablePlaybackId == currentAudio.stablePlaybackId }
    }

    /// Если трек был запущен без очереди, создаём минимальную очередь из одного элемента.
    private func updateQueueIfNeeded(for audio: OVKAudio) {
        if queue.isEmpty {
            queue = [audio]
            currentIndex = 0
        } else {
            currentIndex = queue.firstIndex { $0.stablePlaybackId == audio.stablePlaybackId }
        }
    }

    private func clearObservers() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }
}
