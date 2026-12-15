// OpenVK for Apple Watch
// Файл: WatchAudioPlayer.swift
// Назначение: очередь, фон, перемотка, Now Playing и Bluetooth-маршрут аудио.

import AVFoundation
import Foundation
import MediaPlayer

struct WatchPlaybackItem: Identifiable, Hashable {
    let audio: OVKAudio
    let preferredURL: URL?

    init(audio: OVKAudio, preferredURL: URL? = nil) {
        self.audio = audio
        self.preferredURL = preferredURL
    }

    var id: String { audio.offlineCacheKey }
}

@MainActor
final class WatchAudioPlayer: ObservableObject {
    @Published private(set) var currentAudio: OVKAudio?
    @Published private(set) var isPlaying = false
    @Published private(set) var isPreparingRoute = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var volume: Double
    @Published private(set) var routeName = "Bluetooth не выбран"
    @Published private(set) var hasBluetoothRoute = false
    @Published var errorText: String?

    private let audioSession = AVAudioSession.sharedInstance()
    private var player: AVPlayer?
    private var queue: [WatchPlaybackItem] = []
    private var currentIndex: Int?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var notificationObservers: [NSObjectProtocol] = []
    private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []
    private var isAudioSessionActive = false
    private var playbackGeneration = 0
    private var pendingSeek: UUID?

    init() {
        let storedVolume = UserDefaults.standard.object(forKey: "ovk.watch.playerVolume") as? Double
        volume = min(max(storedVolume ?? 1, 0), 1)
        installAudioSessionObservers()
        installRemoteCommands()
        updateRoute()
    }

    deinit {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        notificationObservers.forEach(NotificationCenter.default.removeObserver)
        remoteCommandTargets.forEach { command, target in command.removeTarget(target) }
    }

    var canPlayPrevious: Bool {
        guard let currentIndex else { return false }
        return currentIndex > 0 || currentTime > 3
    }

    var canPlayNext: Bool {
        guard let currentIndex else { return false }
        return currentIndex + 1 < queue.count
    }

    /// Локальный файл всегда имеет приоритет над сетью. Если передана очередь,
    /// кнопки AirPods и экран плеера могут переключать предыдущую/следующую запись.
    func toggle(
        _ audio: OVKAudio,
        preferredURL: URL? = nil,
        queue newQueue: [WatchPlaybackItem]? = nil
    ) {
        let key = audio.offlineCacheKey
        if let newQueue { queue = newQueue }
        var item = WatchPlaybackItem(audio: audio, preferredURL: preferredURL)
        if let index = queue.firstIndex(where: { $0.id == key }) {
            currentIndex = index
            item = queue[index]
        } else {
            queue = [item]
            currentIndex = 0
        }

        // Если поток оборвался, повторный выбор скачанного трека открывает файл.
        let local = WatchAudioCacheManager.shared.cachedURL(for: audio) ?? item.preferredURL
        let playingURL = (player?.currentItem?.asset as? AVURLAsset)?.url
        if isCurrent(audio), player != nil, local == nil || playingURL == local {
            toggleCurrent()
            return
        }
        Task { await start(item) }
    }

    func toggleCurrent() {
        guard player != nil else { return }
        if isPlaying { pause() }
        else { Task { await resume() } }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlayingPlaybackState()
    }

    func stop() {
        playbackGeneration += 1
        pendingSeek = nil
        player?.pause()
        removePlayerObservers()
        player = nil
        currentAudio = nil
        currentIndex = nil
        queue = []
        currentTime = 0
        duration = 0
        isPlaying = false
        isPreparingRoute = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        deactivateAudioSession()
    }

    func seek(to seconds: TimeInterval) {
        guard let player, seconds.isFinite else { return }
        let target = duration > 0 ? min(max(seconds, 0), duration) : max(seconds, 0)
        let request = UUID()
        pendingSeek = request
        currentTime = target
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.pendingSeek == request else { return }
                self.pendingSeek = nil
                if !finished, let actual = self.player?.currentTime().seconds, actual.isFinite {
                    self.currentTime = max(0, actual)
                }
                self.updateNowPlayingPlaybackState()
            }
        }
        updateNowPlayingPlaybackState()
    }

    func skip(by seconds: TimeInterval) {
        seek(to: currentTime + seconds)
    }

    func setVolume(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        volume = clamped
        player?.volume = Float(clamped)
        UserDefaults.standard.set(clamped, forKey: "ovk.watch.playerVolume")
    }

    func playPrevious() {
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        guard let currentIndex, currentIndex > 0 else { return }
        self.currentIndex = currentIndex - 1
        let item = queue[currentIndex - 1]
        Task { await start(item) }
    }

    func playNext() {
        guard let currentIndex, currentIndex + 1 < queue.count else { return }
        self.currentIndex = currentIndex + 1
        let item = queue[currentIndex + 1]
        Task { await start(item) }
    }

    /// Повторно вызывает системный выбор Bluetooth-маршрута. Если AirPods уже
    /// использовались с часами, watchOS обычно выбирает их автоматически.
    func retryAudioRoute() async {
        isAudioSessionActive = false
        do {
            try await activateAudioSession()
            errorText = nil
        } catch {
            errorText = "Не удалось выбрать AirPods/Bluetooth: \(error.localizedDescription)"
        }
    }

    func isCurrent(_ audio: OVKAudio) -> Bool {
        currentAudio?.offlineCacheKey == audio.offlineCacheKey
    }

    private func start(_ item: WatchPlaybackItem) async {
        guard let url = WatchAudioCacheManager.shared.cachedURL(for: item.audio)
                ?? item.preferredURL.flatMap({ FileManager.default.fileExists(atPath: $0.path) ? $0 : nil })
                ?? item.audio.playbackURL else {
            errorText = "У этой записи нет локального файла или прямой ссылки."
            return
        }

        playbackGeneration += 1
        pendingSeek = nil
        let generation = playbackGeneration
        isPreparingRoute = true
        errorText = nil
        do {
            try await activateAudioSession()
            guard generation == playbackGeneration else { return }
            removePlayerObservers()
            player?.pause()
            let newPlayer = AVPlayer(url: url)
            newPlayer.volume = Float(volume)
            player = newPlayer
            currentAudio = item.audio
            currentTime = 0
            duration = TimeInterval(item.audio.duration ?? 0)
            installPlayerObservers(on: newPlayer)
            publishNowPlaying(for: item.audio)
            newPlayer.play()
            isPlaying = true
            updateNowPlayingPlaybackState()
        } catch {
            errorText = "Не удалось запустить аудио: \(error.localizedDescription)"
            isPlaying = false
        }
        isPreparingRoute = false
    }

    private func resume() async {
        do {
            try await activateAudioSession()
            player?.play()
            isPlaying = player != nil
            errorText = nil
            updateNowPlayingPlaybackState()
        } catch {
            errorText = "Не удалось продолжить аудио: \(error.localizedDescription)"
        }
    }

    /// Для long-form audio на watchOS необходим асинхронный activate: при
    /// отсутствии выбранных наушников система сама показывает route picker.
    private func activateAudioSession() async throws {
        if !isAudioSessionActive {
            try audioSession.setCategory(
                .playback,
                mode: .default,
                policy: .longFormAudio,
                options: []
            )
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                audioSession.activate(options: []) { activated, error in
                    if let error { continuation.resume(throwing: error) }
                    else if activated { continuation.resume(returning: ()) }
                    else { continuation.resume(throwing: WatchAudioPlayerError.routeNotActivated) }
                }
            }
            isAudioSessionActive = true
        }
        updateRoute()
    }

    private func deactivateAudioSession() {
        guard isAudioSessionActive else { return }
        try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
        isAudioSessionActive = false
        updateRoute()
    }

    private func installPlayerObservers(on player: AVPlayer) {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self, weak player] time in
            Task { @MainActor in
                guard let self, let player, self.player === player, self.pendingSeek == nil else { return }
                let seconds = time.seconds
                if seconds.isFinite { self.currentTime = max(seconds, 0) }
                let itemDuration = player.currentItem?.duration.seconds ?? 0
                if itemDuration.isFinite && itemDuration > 0,
                   abs(self.duration - itemDuration) > 0.25 {
                    self.duration = itemDuration
                    self.updateNowPlayingPlaybackState()
                }
                self.isPlaying = player.timeControlStatus == .playing
            }
        }
        if let item = player.currentItem {
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.canPlayNext { self.playNext() }
                    else {
                        self.isPlaying = false
                        self.currentTime = self.duration
                        self.updateNowPlayingPlaybackState()
                    }
                }
            }
        }
    }

    private func removePlayerObservers() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }

    private func installAudioSessionObservers() {
        let center = NotificationCenter.default
        notificationObservers.append(
            center.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: audioSession,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.updateRoute() }
            }
        )
        notificationObservers.append(
            center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: audioSession,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor in self?.handleInterruption(notification) }
            }
        )
    }

    private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            isPlaying = false
            updateNowPlayingPlaybackState()
        case .ended:
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume) {
                Task { await resume() }
            }
        @unknown default:
            break
        }
    }

    private func updateRoute() {
        let outputs = audioSession.currentRoute.outputs
        let bluetoothTypes: Set<AVAudioSession.Port> = [
            .bluetoothA2DP,
            .bluetoothHFP,
            .bluetoothLE
        ]
        hasBluetoothRoute = outputs.contains { bluetoothTypes.contains($0.portType) }
        routeName = outputs.map(\.portName).filter { !$0.isEmpty }.joined(separator: ", ")
        if routeName.isEmpty { routeName = "Bluetooth не выбран" }
    }

    private func publishNowPlaying(for audio: OVKAudio) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: audio.title ?? audio.displayTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1 : 0
        ]
        if let artist = audio.artist { info[MPMediaItemPropertyArtist] = artist }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func updateNowPlayingPlaybackState() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1 : 0
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func installRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]

        addRemoteTarget(center.playCommand) { player, _ in
            Task { @MainActor in await player.resume() }
        }
        addRemoteTarget(center.pauseCommand) { player, _ in
            Task { @MainActor in player.pause() }
        }
        addRemoteTarget(center.togglePlayPauseCommand) { player, _ in
            Task { @MainActor in player.toggleCurrent() }
        }
        addRemoteTarget(center.nextTrackCommand) { player, _ in
            Task { @MainActor in player.playNext() }
        }
        addRemoteTarget(center.previousTrackCommand) { player, _ in
            Task { @MainActor in player.playPrevious() }
        }
        addRemoteTarget(center.skipForwardCommand) { player, event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor in player.skip(by: interval) }
        }
        addRemoteTarget(center.skipBackwardCommand) { player, event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor in player.skip(by: -interval) }
        }
        addRemoteTarget(center.changePlaybackPositionCommand) { player, event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return }
            Task { @MainActor in player.seek(to: event.positionTime) }
        }
    }

    private func addRemoteTarget(
        _ command: MPRemoteCommand,
        action: @escaping (WatchAudioPlayer, MPRemoteCommandEvent) -> Void
    ) {
        let target = command.addTarget { [weak self] event in
            guard let self else { return .commandFailed }
            action(self, event)
            return .success
        }
        remoteCommandTargets.append((command, target))
    }
}

private enum WatchAudioPlayerError: LocalizedError {
    case routeNotActivated

    var errorDescription: String? {
        "watchOS не выбрала Bluetooth-аудиомаршрут. Подключите AirPods и повторите."
    }
}
