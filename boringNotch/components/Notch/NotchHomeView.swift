//
//  NotchHomeView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-18.
//  Modified by Harsh Vardhan Goswami & Richard Kunkli & Mustafa Ramadan
//

import Combine
import Defaults
import SwiftUI

// MARK: - Music Player Components

struct MusicPlayerView: View {
    @EnvironmentObject var vm: BoringViewModel
    let albumArtNamespace: Namespace.ID

    var body: some View {
        HStack {
            AlbumArtView(vm: vm, albumArtNamespace: albumArtNamespace).padding(.all, 5)
            MusicControlsView().drawingGroup().compositingGroup()
        }
    }
}

struct AlbumArtView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var vm: BoringViewModel
    @ObservedObject private var albumInfo = AlbumInfoStore.shared
    let albumArtNamespace: Namespace.ID
    @State private var hovering = false
    @State private var flipped = false
    @State private var hoverTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if Defaults[.lightingEffect] {
                albumArtBackground
            }
            albumArtButton
        }
    }

    private var albumArtBackground: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .clipped()
            .clipShape(
                RoundedRectangle(
                    cornerRadius: Defaults[.cornerRadiusScaling]
                        ? MusicPlayerImageSizes.cornerRadiusInset.opened
                        : MusicPlayerImageSizes.cornerRadiusInset.closed)
            )
            .aspectRatio(1, contentMode: .fit)
            .scaleEffect(x: 1.3, y: 1.4)
            .rotationEffect(.degrees(92))
            .blur(radius: 40)
            .opacity(musicManager.isPlaying ? 0.5 : 0)
    }

    private var albumArtButton: some View {
        ZStack {
            Button {
                musicManager.openMusicApp()
            } label: {
                ZStack(alignment:.bottomTrailing) {
                    albumArtImage
                        .overlay { AlbumHoverShine(active: hovering) }
                        .opacity(flipped ? 0 : 1)
                    AlbumDetailsCard(info: albumInfo.info, album: musicManager.album,
                                     artist: musicManager.artistName, art: musicManager.albumArt,
                                     isLoading: albumInfo.isLoading)
                        .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                        .opacity(flipped ? 1 : 0)
                    appIconOverlay
                        .opacity(flipped ? 0 : 1)
                }
                .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            }
            .buttonStyle(PlainButtonStyle())
            .scaleEffect((musicManager.isPlaying ? 1 : 0.85) * (hovering ? 1.06 : 1))
            .shadow(color: hovering ? Color(nsColor: musicManager.avgColor).opacity(0.55) : .clear,
                    radius: hovering ? 14 : 0)
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: hovering)
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: flipped)
            .onHover { inside in
                hovering = inside
                hoverTask?.cancel()
                if inside {
                    AlbumInfoStore.shared.load(title: musicManager.songTitle, artist: musicManager.artistName,
                                               album: musicManager.album)
                    // Flip to the details only after a short, deliberate hover.
                    hoverTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        guard !Task.isCancelled else { return }
                        flipped = true
                    }
                } else {
                    flipped = false
                }
            }
            .help(flipped ? "Click to open \(musicManager.album.isEmpty ? "the player" : musicManager.album)" : "")
            
            albumArtDarkOverlay
        }
    }

    private var albumArtDarkOverlay: some View {
        Rectangle()
            .aspectRatio(1, contentMode: .fit)
            .foregroundColor(Color.black)
            .opacity(musicManager.isPlaying ? 0 : 0.8)
            .blur(radius: 50)
    }
                

    private var albumArtImage: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .aspectRatio(1, contentMode: .fit)
            .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
            .clipped()
            .clipShape(
                RoundedRectangle(
                    cornerRadius: Defaults[.cornerRadiusScaling]
                        ? MusicPlayerImageSizes.cornerRadiusInset.opened
                        : MusicPlayerImageSizes.cornerRadiusInset.closed)
            )
    }

    @ViewBuilder
    private var appIconOverlay: some View {
        if vm.notchState == .open && !musicManager.usingAppIconForArtwork {
            AppIcon(for: musicManager.bundleIdentifier ?? "com.apple.Music")
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 30, height: 30)
                .offset(x: 10, y: 10)
                .transition(.scale.combined(with: .opacity))
                .zIndex(2)
        }
    }
}

struct MusicControlsView: View {
    @ObservedObject var musicManager = MusicManager.shared
        @EnvironmentObject var vm: BoringViewModel
        @ObservedObject var webcamManager = WebcamManager.shared
    @State private var sliderValue: Double = 0
    @State private var dragging: Bool = false
    @State private var lastDragged: Date = .distantPast
    @Default(.musicControlSlots) private var slotConfig
    @Default(.musicControlSlotLimit) private var slotLimit
    @Default(.showLyrics) private var showLyrics
    @Default(.lyricsExpanded) private var lyricsExpanded

    var body: some View {
        VStack(alignment: .leading) {
            songInfoAndSlider
            slotToolbar
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var songInfoAndSlider: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 4) {
                songInfo(width: geo.size.width)
                musicSlider
            }
        }
        .padding(.top, 10)
        .padding(.leading, 5)
    }

    @ViewBuilder
    private func songInfo(width: CGFloat) -> some View {
        if showLyrics && lyricsExpanded && musicManager.hasSyncedLyrics {
            ExpandedLyricsView(width: width)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { lyricsExpanded = false } }
                .help("Click to show the song title again")
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
        } else {
            compactSongInfo(width: width)
                .transition(.opacity)
        }
    }

    private func compactSongInfo(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MarqueeText(
                $musicManager.songTitle, font: .headline, nsFont: .headline, textColor: .white,
                frameWidth: width)
            MarqueeText(
                $musicManager.artistName,
                font: .headline,
                nsFont: .headline,
                textColor: Defaults[.playerColorTinting]
                    ? Color(nsColor: musicManager.avgColor)
                        .ensureMinimumBrightness(factor: 0.6) : .gray,
                frameWidth: width
            )
            .fontWeight(.medium)
            if showLyrics {
                TimelineView(.animation(minimumInterval: 0.25)) { timeline in
                    let line = LyricsClock.line(at: timeline.date, music: musicManager, flattenPlain: true)
                    let isPersian = line.unicodeScalars.contains { scalar in
                        let v = scalar.value
                        return v >= 0x0600 && v <= 0x06FF
                    }
                    MarqueeText(
                        .constant(line),
                        font: .subheadline,
                        nsFont: .subheadline,
                        textColor: musicManager.isFetchingLyrics || !musicManager.hasSyncedLyrics
                            ? .gray.opacity(0.7) : .white.opacity(0.9),
                        frameWidth: width
                    )
                    .font(isPersian ? .custom("Vazirmatn-Regular", size: NSFont.preferredFont(forTextStyle: .subheadline).pointSize) : .subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .id(line)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .animation(.easeOut(duration: 0.25), value: line)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard musicManager.hasSyncedLyrics else { return }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { lyricsExpanded = true }
                }
                .help(musicManager.hasSyncedLyrics ? "Click to show more lyric lines" : "")
            }
        }
    }

    private var musicSlider: some View {
        TimelineView(.animation(minimumInterval: musicManager.playbackRate > 0 ? 0.1 : nil)) { timeline in
            MusicSliderView(
                sliderValue: $sliderValue,
                duration: $musicManager.songDuration,
                lastDragged: $lastDragged,
                color: musicManager.avgColor,
                dragging: $dragging,
                currentDate: timeline.date,
                timestampDate: musicManager.timestampDate,
                elapsedTime: musicManager.elapsedTime,
                playbackRate: musicManager.playbackRate,
                isPlaying: musicManager.isPlaying
            ) { newValue in
                MusicManager.shared.seek(to: newValue)
            }
            .padding(.top, 5)
            .frame(height: 36)
        }
    }

    private var slotToolbar: some View {
        let slots = activeSlots
        return HStack(spacing: 6) {
            ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                slotView(for: slot)
                    .frame(alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var activeSlots: [MusicControlButton] {
        let sanitizedLimit = min(
            max(slotLimit, MusicControlButton.minSlotCount),
            MusicControlButton.maxSlotCount
        )
        let padded = slotConfig.padded(to: sanitizedLimit, filler: .none)
        let result = Array(padded.prefix(sanitizedLimit))
        // If calendar and camera are both visible alongside music, hide the edge slots
        let shouldHideEdges = Defaults[.showCalendar] && Defaults[.showMirror] && webcamManager.cameraAvailable && vm.isCameraExpanded
        if shouldHideEdges && result.count >= 5 {
            return Array(result.dropFirst().dropLast())
        }

        return result
    }

    @ViewBuilder
    private func slotView(for slot: MusicControlButton) -> some View {
        switch slot {
        case .shuffle:
            HoverButton(icon: "shuffle", iconColor: musicManager.isShuffled ? .red : .primary, scale: .medium) {
                MusicManager.shared.toggleShuffle()
            }
        case .previous:
            HoverButton(icon: "backward.fill", scale: .medium) {
                MusicManager.shared.previousTrack()
            }
        case .playPause:
            HoverButton(icon: musicManager.isPlaying ? "pause.fill" : "play.fill", scale: .large) {
                MusicManager.shared.togglePlay()
            }
        case .next:
            HoverButton(icon: "forward.fill", scale: .medium) {
                MusicManager.shared.nextTrack()
            }
        case .repeatMode:
            HoverButton(icon: repeatIcon, iconColor: repeatIconColor, scale: .medium) {
                MusicManager.shared.toggleRepeat()
            }
        case .volume:
            VolumeControlView()
        case .favorite:
            FavoriteControlButton()
        case .goBackward:
            HoverButton(icon: "gobackward.15", scale: .medium) {
                MusicManager.shared.skip(seconds: -15)
            }
        case .goForward:
            HoverButton(icon: "goforward.15", scale: .medium) {
                MusicManager.shared.skip(seconds: 15)
            }
        case .lyrics:
            HoverButton(icon: showLyrics ? "quote.bubble.fill" : "quote.bubble",
                        iconColor: showLyrics ? .white : .gray, scale: .medium) {
                MusicManager.shared.toggleLyrics()
            }
            .help(showLyrics ? "Hide lyrics" : "Show lyrics")
        case .none:
            Color.clear.frame(height: 1)
        }
    }

    private var repeatIcon: String {
        switch musicManager.repeatMode {
        case .off:
            return "repeat"
        case .all:
            return "repeat"
        case .one:
            return "repeat.1"
        }
    }

    private var repeatIconColor: Color {
        switch musicManager.repeatMode {
        case .off:
            return .primary
        case .all, .one:
            return .red
        }
    }
}

struct FavoriteControlButton: View {
    @ObservedObject var musicManager = MusicManager.shared

    var body: some View {
        HoverButton(icon: iconName, iconColor: iconColor, scale: .medium) {
            MusicManager.shared.toggleFavoriteTrack()
        }
        .disabled(!musicManager.canFavoriteTrack)
        .opacity(musicManager.canFavoriteTrack ? 1 : 0.35)
    }

    private var iconName: String {
        musicManager.isFavoriteTrack ? "heart.fill" : "heart"
    }

    private var iconColor: Color {
        musicManager.isFavoriteTrack ? .red : .primary
    }
}

private extension Array where Element == MusicControlButton {
    func padded(to length: Int, filler: MusicControlButton) -> [MusicControlButton] {
        if count >= length { return self }
        return self + Array(repeating: filler, count: length - count)
    }
}

// MARK: - Volume Control View

struct VolumeControlView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @State private var volumeSliderValue: Double = 0.5
    @State private var dragging: Bool = false
    @State private var showVolumeSlider: Bool = false
    @State private var lastVolumeUpdateTime: Date = Date.distantPast
    private let volumeUpdateThrottle: TimeInterval = 0.1
    
    var body: some View {
        HStack(spacing: 4) {
            Button(action: {
                if musicManager.volumeControlSupported {
                    withAnimation(.easeInOut(duration: 0.12)) {
                        showVolumeSlider.toggle()
                    }
                }
            }) {
                Image(systemName: volumeIcon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(musicManager.volumeControlSupported ? .white : .gray)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!musicManager.volumeControlSupported)
            .frame(width: 24)

            if showVolumeSlider && musicManager.volumeControlSupported {
                CustomSlider(
                    value: $volumeSliderValue,
                    range: 0.0...1.0,
                    color: .white,
                    dragging: $dragging,
                    lastDragged: .constant(Date.distantPast),
                    onValueChange: { newValue in
                        MusicManager.shared.setVolume(to: newValue)
                    },
                    onDragChange: { newValue in
                        let now = Date()
                        if now.timeIntervalSince(lastVolumeUpdateTime) > volumeUpdateThrottle {
                            MusicManager.shared.setVolume(to: newValue)
                            lastVolumeUpdateTime = now
                        }
                    }
                )
                .frame(width: 48, height: 8)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .clipped()
        .onReceive(musicManager.$volume) { volume in
            if !dragging {
                volumeSliderValue = volume
            }
        }
        .onReceive(musicManager.$volumeControlSupported) { supported in
            if !supported {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showVolumeSlider = false
                }
            }
        }
        .onChange(of: showVolumeSlider) { _, isShowing in
            if isShowing {
                // Sync volume from app when slider appears
                Task {
                    await MusicManager.shared.syncVolumeFromActiveApp()
                }
            }
        }
        .onDisappear {
            // volumeUpdateTask?.cancel() // No longer needed
        }
    }
    
    
    private var volumeIcon: String {
        if !musicManager.volumeControlSupported {
            return "speaker.slash"
        } else if volumeSliderValue == 0 {
            return "speaker.slash.fill"
        } else if volumeSliderValue < 0.33 {
            return "speaker.1.fill"
        } else if volumeSliderValue < 0.66 {
            return "speaker.2.fill"
        } else {
            return "speaker.3.fill"
        }
    }
}

// MARK: - Main View

struct NotchHomeView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var webcamManager = WebcamManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    let albumArtNamespace: Namespace.ID

    var body: some View {
        Group {
            if !coordinator.firstLaunch {
                mainContent
            }
        }
        // simplified: use a straightforward opacity transition
        .transition(.opacity)
    }

    private var shouldShowCamera: Bool {
        Defaults[.showMirror] && webcamManager.cameraAvailable && vm.isCameraExpanded
    }

    private var mainContent: some View {
        HStack(alignment: .top, spacing: (shouldShowCamera && Defaults[.showCalendar]) ? 10 : 15) {
            MusicPlayerView(albumArtNamespace: albumArtNamespace)

            if Defaults[.showCalendar] {
                CalendarView()
                    .frame(width: shouldShowCamera ? 170 : 215)
                    .onHover { isHovering in
                        vm.isHoveringCalendar = isHovering
                    }
                    .environmentObject(vm)
                    .transition(.opacity)
            }

            if shouldShowCamera {
                CameraPreviewView(webcamManager: webcamManager)
                    .scaledToFit()
                    .opacity(vm.notchState == .closed ? 0 : 1)
                    .blur(radius: vm.notchState == .closed ? 20 : 0)
                    .animation(.interactiveSpring(response: 0.32, dampingFraction: 0.76, blendDuration: 0), value: shouldShowCamera)
            }
        }
        .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
        .blur(radius: vm.notchState == .closed ? 30 : 0)
    }
}

struct MusicSliderView: View {
    @Binding var sliderValue: Double
    @Binding var duration: Double
    @Binding var lastDragged: Date
    var color: NSColor
    @Binding var dragging: Bool
    let currentDate: Date
    let timestampDate: Date
    let elapsedTime: Double
    let playbackRate: Double
    let isPlaying: Bool
    var onValueChange: (Double) -> Void


    var body: some View {
        VStack {
            CustomSlider(
                value: $sliderValue,
                range: 0...duration,
                color: Defaults[.sliderColor] == SliderColorEnum.albumArt
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.8)
                    : Defaults[.sliderColor] == SliderColorEnum.accent ? .effectiveAccent : .white,
                dragging: $dragging,
                lastDragged: $lastDragged,
                onValueChange: onValueChange
            )
            .frame(height: 10, alignment: .center)

            HStack {
                Text(timeString(from: sliderValue))
                Spacer()
                Text(timeString(from: duration))
            }
            .fontWeight(.medium)
            .foregroundColor(
                Defaults[.playerColorTinting]
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.6) : .gray
            )
            .font(.caption)
        }
        .onChange(of: currentDate) {
           guard !dragging, timestampDate.timeIntervalSince(lastDragged) > -1 else { return }
            sliderValue = MusicManager.shared.estimatedPlaybackPosition(at: currentDate)
        }
    }

    func timeString(from seconds: Double) -> String {
        let totalMinutes = Int(seconds) / 60
        let remainingSeconds = Int(seconds) % 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        } else {
            return String(format: "%d:%02d", minutes, remainingSeconds)
        }
    }
}

struct CustomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var color: Color = .white
    @Binding var dragging: Bool
    @Binding var lastDragged: Date
    var onValueChange: ((Double) -> Void)?
    var onDragChange: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = CGFloat(dragging ? 9 : 5)
            let rangeSpan = range.upperBound - range.lowerBound

            let progress = rangeSpan == .zero ? 0 : (value - range.lowerBound) / rangeSpan
            let filledTrackWidth = min(max(progress, 0), 1) * width

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.gray.opacity(0.3))
                    .frame(height: height)

                Rectangle()
                    .fill(color)
                    .frame(width: filledTrackWidth, height: height)
            }
            .cornerRadius(height / 2)
            .frame(height: 10)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        withAnimation {
                            dragging = true
                        }
                        let newValue = range.lowerBound + Double(gesture.location.x / width) * rangeSpan
                        value = min(max(newValue, range.lowerBound), range.upperBound)
                        onDragChange?(value)
                    }
                    .onEnded { _ in
                        onValueChange?(value)
                        dragging = false
                        lastDragged = Date()
                    }
            )
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dragging)
        }
    }
}


// MARK: - Lyrics (notchmac)

/// Works out which lyric line belongs to "now" for a given timeline date.
enum LyricsClock {
    static func elapsed(at date: Date, music: MusicManager) -> Double {
        guard music.isPlaying else { return music.elapsedTime }
        let delta = date.timeIntervalSince(music.timestampDate)
        let progressed = music.elapsedTime + (delta * music.playbackRate)
        return min(max(progressed, 0), max(music.songDuration, 0))
    }

    /// The line to show. With `flattenPlain`, unsynced lyrics become one long scrolling line;
    /// otherwise they return "" (the closed notch only shows lines it can follow in time).
    static func line(at date: Date, music: MusicManager, flattenPlain: Bool) -> String {
        if music.isFetchingLyrics { return flattenPlain ? "Loading lyrics…" : "" }
        if music.hasSyncedLyrics { return music.lyricLine(at: elapsed(at: date, music: music)) }
        guard flattenPlain else { return "" }
        let trimmed = music.currentLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "No lyrics found" : trimmed.replacingOccurrences(of: "\n", with: " ")
    }
}

/// Three lyric lines (previous, current, next) in place of title + artist + one line.
struct ExpandedLyricsView: View {
    @ObservedObject var musicManager = MusicManager.shared
    let width: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.2)) { timeline in
            let w = musicManager.lyricWindow(at: LyricsClock.elapsed(at: timeline.date, music: musicManager))
            VStack(alignment: .leading, spacing: 1) {
                Text(w.previous.isEmpty ? " " : w.previous)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.38))
                Text(w.current)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.8)
                Text(w.next.isEmpty ? " " : w.next)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: width, alignment: .leading)
            .id(w.index)
            .transition(.asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity)))
            .animation(.easeOut(duration: 0.3), value: w.index)
        }
        .frame(width: width, height: 47, alignment: .topLeading)
        .clipped()
    }
}

/// The current lyric line, shown in a strip under the closed notch while music plays.
struct ClosedNotchLyrics: View {
    @ObservedObject var musicManager = MusicManager.shared
    let width: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.2)) { timeline in
            let line = LyricsClock.line(at: timeline.date, music: musicManager, flattenPlain: false)
            Text(line)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(
                    Defaults[.coloredSpectrogram]
                        ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.75)
                        : Color.white.opacity(0.92)
                )
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: width)
                .id(line)
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)))
                .animation(.easeOut(duration: 0.3), value: line)
        }
        .frame(width: width, height: 16)
        .clipped()
        .padding(.bottom, 7)
    }
}


// MARK: - Album details (notchmac)

struct AlbumInfo: Equatable {
    var album: String
    var year: String?
    var genre: String?
    var trackNumber: Int?
    var trackCount: Int?
    var copyright: String?
}

/// Looks up album details for the playing track via the public iTunes Search API, cached per track.
@MainActor
final class AlbumInfoStore: ObservableObject {
    static let shared = AlbumInfoStore()
    @Published private(set) var info: AlbumInfo?
    @Published private(set) var isLoading = false
    private var key = ""
    private var cache: [String: AlbumInfo] = [:]
    private var task: Task<Void, Never>?

    func load(title: String, artist: String, album: String) {
        let k = "\(title)|\(artist)|\(album)"
        guard k != key || (info == nil && !isLoading) else { return }
        key = k
        if let hit = cache[k] { info = hit; isLoading = false; return }
        info = nil
        guard !title.isEmpty else { return }
        isLoading = true
        task?.cancel()
        task = Task { [weak self] in
            let result = await Self.fetch(title: title, artist: artist, album: album)
            guard let self, !Task.isCancelled, self.key == k else { return }
            if let result { self.cache[k] = result }
            self.info = result
            self.isLoading = false
        }
    }

    private static func norm(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func json(_ url: URL) async -> [[String: Any]] {
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return obj["results"] as? [[String: Any]] ?? []
    }

    private static func fetch(title: String, artist: String, album: String) async -> AlbumInfo? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            .init(name: "term", value: "\(title) \(artist)"),
            .init(name: "entity", value: "song"),
            .init(name: "limit", value: "10"),
        ]
        guard let url = comps.url else { return nil }
        let results = await json(url)
        guard !results.isEmpty else {
            return album.isEmpty ? nil : AlbumInfo(album: album)
        }
        let wantAlbum = norm(album)
        let wantArtist = norm(artist)
        func str(_ r: [String: Any], _ k: String) -> String { (r[k] as? String) ?? "" }
        let pick = results.first { !wantAlbum.isEmpty && norm(str($0, "collectionName")) == wantAlbum }
            ?? results.first { norm(str($0, "artistName")).contains(wantArtist) && !str($0, "collectionName").hasSuffix("- Single") }
            ?? results.first!

        var info = AlbumInfo(
            album: album.isEmpty ? str(pick, "collectionName") : album,
            year: String(str(pick, "releaseDate").prefix(4)).nilIfEmpty,
            genre: str(pick, "primaryGenreName").nilIfEmpty,
            trackNumber: pick["trackNumber"] as? Int,
            trackCount: pick["trackCount"] as? Int
        )
        if let id = pick["collectionId"] as? Int,
           let lookup = URL(string: "https://itunes.apple.com/lookup?id=\(id)"),
           let col = await json(lookup).first {
            info.copyright = (col["copyright"] as? String)?.nilIfEmpty
            if let g = col["primaryGenreName"] as? String, !g.isEmpty { info.genre = g }
            if let c = col["trackCount"] as? Int { info.trackCount = c }
        }
        return info
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// A soft light sweep across the cover while hovered.
struct AlbumHoverShine: View {
    let active: Bool
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { geo in
            LinearGradient(colors: [.clear, .white.opacity(0.35), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: geo.size.width * 0.5)
                .rotationEffect(.degrees(20))
                .offset(x: phase * geo.size.width * 1.4)
                .opacity(active ? 1 : 0)
        }
        .clipped()
        .allowsHitTesting(false)
        .onChange(of: active) { _, on in
            guard on else { phase = -1; return }
            phase = -1
            withAnimation(.easeInOut(duration: 0.6)) { phase = 1 }
        }
    }
}

/// The back of the cover: album details over a blurred copy of the artwork.
struct AlbumDetailsCard: View {
    let info: AlbumInfo?
    let album: String
    let artist: String
    let art: NSImage
    let isLoading: Bool

    private var cornerRadius: CGFloat {
        Defaults[.cornerRadiusScaling] ? MusicPlayerImageSizes.cornerRadiusInset.opened
            : MusicPlayerImageSizes.cornerRadiusInset.closed
    }

    var body: some View {
        ZStack {
            Image(nsImage: art)
                .resizable()
                .aspectRatio(1, contentMode: .fill)
                .blur(radius: 14)
                .overlay(Color.black.opacity(0.55))
            VStack(alignment: .leading, spacing: 2) {
                (Text(Image(systemName: "opticaldisc"))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.6))
                 + Text(" " + (info?.album ?? (album.isEmpty ? "Unknown album" : album)))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(artist)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                if isLoading && info == nil {
                    ProgressView().controlSize(.mini).padding(.top, 2)
                } else if let info {
                    let bits = [info.year, info.genre].compactMap { $0 }
                    if !bits.isEmpty {
                        Text(bits.joined(separator: " · "))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    if let n = info.trackNumber, let c = info.trackCount {
                        Text("Track \(n) of \(c)")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    } else if let c = info.trackCount {
                        Text("\(c) tracks")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer(minLength: 0)
                    if let copy = info.copyright {
                        Text(copy)
                            .font(.system(size: 6.5))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}
