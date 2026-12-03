import SwiftUI

struct StatsView: View {
    @ObservedObject var player: PlayerService
    @ObservedObject private var stats = ListeningStatsStore.shared
    @ObservedObject private var albumHistory = AlbumHistoryStore.shared
    @State private var range: StatsRange = .week
    /// Releases found by searching for a top album that isn't in `AlbumHistoryStore`, so its
    /// row can open the album page. Kept across range switches; a miss is remembered as nil so
    /// a range flip doesn't search for it again.
    @State private var resolvedAlbums: [AlbumKey: Album?] = [:]

    enum StatsRange: String, CaseIterable, Identifiable {
        case week = "Week"
        case month = "Month"
        // Spelled out like its three neighbours. Each segment is ~92pt wide and "3 Months" fits
        // with room to spare, so the abbreviation bought nothing and cost the row its consistency.
        case threeMonths = "3 Months"
        case year = "Year"
        case allTime = "All Time"

        var id: String { rawValue }

        /// Nil for `allTime`, which has no cutoff to compute.
        ///
        /// In practice "all time" is bounded anyway: `ListeningStatsStore` prunes at 396 days,
        /// so this is at most a month more than Year. It is still worth having — that month is
        /// invisible under Year, and the label stops promising a window the data does not have.
        var days: Int? {
            switch self {
            case .week: return 7
            case .month: return 30
            case .threeMonths: return 90
            case .year: return 365
            case .allTime: return nil
            }
        }
    }

    private struct ArtistStat: Identifiable {
        let name: String
        let count: Int
        var id: String { name }
    }

    private struct AlbumStat: Identifiable {
        let key: AlbumKey
        let count: Int
        /// The most recent play's artwork — a song from a release carries the release's art.
        let thumbnailUrl: String?
        var id: AlbumKey { key }
    }

    private struct SongStat: Identifiable {
        let track: Track
        let count: Int
        var id: String { track.id }
    }

    /// The rank column, and the two divider insets derived from it: a hairline must start at
    /// the leading edge of the *text*, never under the rank or the artwork.
    private static let rankWidth = Theme.Space.xl                                    // 24
    private static let artistTextLeading = rankWidth + Theme.Space.md                // 36
    private static let songTextLeading =
        rankWidth + Theme.Space.md + Theme.ArtSize.row + Theme.Space.md              // 96

    private var since: Date {
        guard let days = range.days else { return .distantPast }
        return Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
    }

    private var eventsInRange: [PlayEvent] {
        stats.events(since: since)
    }

    private var topArtists: [ArtistStat] {
        PlayRanking.top(eventsInRange, by: \.track.artist, limit: 10)
            .map { ArtistStat(name: $0.key, count: $0.count) }
    }

    private var topSongs: [SongStat] {
        var tracksByID: [String: Track] = [:]
        for event in eventsInRange { tracksByID[event.track.id] = event.track }
        return PlayRanking.top(eventsInRange, by: \.track.id, limit: 10)
            .compactMap { entry in tracksByID[entry.key].map { SongStat(track: $0, count: entry.count) } }
    }

    private var topAlbums: [AlbumStat] {
        var art: [AlbumKey: (Date, String)] = [:]
        for event in eventsInRange {
            guard let key = AlbumKey(event.track), let url = event.track.thumbnailUrl else { continue }
            if (art[key]?.0 ?? .distantPast) <= event.playedAt { art[key] = (event.playedAt, url) }
        }
        return PlayRanking.topAlbums(eventsInRange, limit: 10)
            .map { AlbumStat(key: $0.key, count: $0.count, thumbnailUrl: art[$0.key]?.1) }
    }

    /// The release a row opens: one already opened (and so in history) first, else what a
    /// search turned up.
    private func album(for key: AlbumKey) -> Album? {
        albumHistory.albums.first(where: key.matches) ?? resolvedAlbums[key] ?? nil
    }

    /// Looks up the top albums that have never been opened, one search each, so their rows
    /// can link to the album page. A row whose search finds nothing that matches by name stays
    /// a plain row — opening the wrong release would be worse than opening none.
    private func resolveAlbums(_ keys: [AlbumKey]) async {
        for key in keys where resolvedAlbums[key] == nil
            && !albumHistory.albums.contains(where: key.matches) {
            let results = (try? await InnerTubeClient.searchAlbums(query: "\(key.title) \(key.artist)", limit: 5)) ?? []
            if Task.isCancelled { return }
            resolvedAlbums[key] = .some(results.first(where: key.matches))
        }
    }

    private var totalListeningSeconds: Int {
        eventsInRange.reduce(0) { $0 + $1.secondsPlayed }
    }

    /// Every distinct artist in range — *not* `topArtists.count`, which is capped at 10 and so
    /// reported a permanent, wrong "10" next to two correct numbers.
    private var distinctArtistCount: Int {
        Set(eventsInRange.map(\.track.artist)).count
    }

    var body: some View {
        // A header row above the scroll view rather than `.safeAreaInset(edge: .top)`.
        //
        // The inset is measured from the scroll content, so every time the numbers changed size
        // — switching range, history loading in — the inset was recomputed and the whole page
        // jumped. As a sibling in a VStack its height is its own business and nothing below it
        // moves.
        VStack(spacing: 0) {
            rangePicker
            ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                if eventsInRange.isEmpty {
                    ContentUnavailableView(
                        "No Listening History",
                        systemImage: "chart.bar",
                        description: Text("Play something and this range will fill up.")
                    )
                    // Given the height the sections would have taken, so it centres the way the
                    // identical empty states on Liked Songs and Downloads do. A top padding
                    // pinned it under the range picker with ~450pt of black beneath, which reads
                    // as a screen that failed to finish rather than as a state.
                    .frame(maxWidth: .infinity, minHeight: 420)
                } else {
                    summaryRow

                    if !topArtists.isEmpty {
                        section("Top Artists") {
                            ForEach(Array(topArtists.enumerated()), id: \.element.id) { index, artist in
                                artistRow(rank: index + 1, artist: artist)
                                if artist.id != topArtists.last?.id {
                                    hairline(leading: Self.artistTextLeading)
                                }
                            }
                        }
                    }

                    if !topAlbums.isEmpty {
                        section("Top Albums") {
                            ForEach(Array(topAlbums.enumerated()), id: \.element.id) { index, album in
                                albumRow(rank: index + 1, album: album)
                                if album.id != topAlbums.last?.id {
                                    hairline(leading: Self.songTextLeading)
                                }
                            }
                        }
                    }

                    if !topSongs.isEmpty {
                        section("Top Songs") {
                            ForEach(Array(topSongs.enumerated()), id: \.element.id) { index, song in
                                songRow(rank: index + 1, song: song)
                                if song.id != topSongs.last?.id {
                                    hairline(leading: Self.songTextLeading)
                                }
                            }
                        }
                    }
                }
            }
            // R1: the screen's one gutter, declared once on the outermost content container.
            .padding(.horizontal, Theme.Metrics.gutter)
            .padding(.vertical, Theme.Space.lg)
            .transportClearance()
        }
            .background(Theme.screenBackground)
        }
        .background(Theme.screenBackground)
        .task(id: topAlbums.map(\.key)) { await resolveAlbums(topAlbums.map(\.key)) }
        .navigationTitle("Your Stats")
        .compactNavigationTitle()
    }

    /// Pinned rather than scrolled: it is the only control on the screen, and it used to
    /// disappear above the numbers it changes.
    private var rangePicker: some View {
        Picker("Range", selection: $range) {
            ForEach(StatsRange.allCases) { r in
                Text(r.rawValue).tag(r)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Theme.Metrics.gutter)
        .padding(.vertical, Theme.Space.sm)
        // No material here. `.bar` blurs whatever passes beneath it, and nothing does: this is a
        // sibling above the `ScrollView`, not an overlay on it. All it produced was an opaque
        // strip ending in a hard, unblended edge against the black below — while the same nav
        // area on Liked Songs and Downloads, reached from the same list, is plain. The outer
        // stack's `Theme.background` already paints this region.
    }

    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            Text(title)
                .font(.shelfHeader)
                .foregroundStyle(.primary)
            VStack(spacing: 0) { content() }
        }
    }

    private var summaryRow: some View {
        HStack(spacing: Theme.Space.md) {
            statCard(value: "\(eventsInRange.count)", label: "Plays")
            statCard(value: formattedDuration(totalListeningSeconds), label: "Listened")
            statCard(value: "\(distinctArtistCount)", label: "Artists")
        }
    }

    private func statCard(value: String, label: String) -> some View {
        VStack(spacing: Theme.Space.xs) {
            Text(value)
                .font(.statValue)
                .foregroundStyle(.primary)
                // "127h 45m" used to wrap and inflate all three equal-height cards.
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.meta)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.lg)
        // R5: this sits directly on the background inside a scroll, where glass renders as a
        // flat gray box and costs a render pass.
        .background(Theme.card, in: Theme.Radius.rect(Theme.Radius.card))
    }

    private func artistRow(rank: Int, artist: ArtistStat) -> some View {
        HStack(spacing: Theme.Space.md) {
            rankLabel(rank)
            Text(artist.name)
                .font(.rowTitle)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: Theme.Space.md)
            playCount(artist.count)
        }
        .padding(.vertical, Theme.Metrics.rowVertical)
    }

    @ViewBuilder
    private func albumRow(rank: Int, album: AlbumStat) -> some View {
        let label = HStack(spacing: Theme.Space.md) {
            rankLabel(rank)
            RemoteImage(url: album.thumbnailUrl, size: Theme.ArtSize.row)
            VStack(alignment: .leading, spacing: Theme.Metrics.labelSpacing) {
                Text(album.key.title)
                    .font(.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(album.key.artist)
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Theme.Space.md)
            playCount(album.count)
        }
        .padding(.vertical, Theme.Metrics.rowVertical)
        .contentShape(Rectangle())

        // A `LibraryDestination` value, not a destination of this screen's own: on the Mac a
        // link carrying a type no inner stack registers is taken by the split view's detail
        // stack and replaces the transport bar with it.
        if let resolved = self.album(for: album.key) {
            NavigationLink(value: LibraryDestination.album(resolved)) { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }

    private func songRow(rank: Int, song: SongStat) -> some View {
        HStack(spacing: Theme.Space.md) {
            rankLabel(rank)
            // TrackRow owns the artwork, the type, the now-playing state and its own trailing
            // controls, so this row matches every other song row in the app. The play count is
            // the only thing this screen adds, and it sits outside TrackRow.
            TrackRow(
                track: song.track,
                isActive: player.currentTrack?.id == song.track.id,
                onTap: {
                    player.play(track: song.track, context: topSongs.map(\.track), contextTitle: "Top Songs")
                }
            )
            playCount(song.count)
        }
        .padding(.vertical, Theme.Metrics.rowVertical)
        .trackActions(track: song.track, player: player)
    }

    /// `minWidth`, not `width`: `.meta` is `.caption`, so at accessibility text sizes even a
    /// two-digit rank outgrows the 24pt column and a hard frame clipped it to "1…". The column
    /// still measures 24 at every normal size, which is what keeps the hairlines below lined up
    /// with the text they're inset to.
    private func rankLabel(_ rank: Int) -> some View {
        Text("\(rank)")
            .font(.meta)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(minWidth: Self.rankWidth, alignment: .leading)
    }

    /// One wording for both tables — artists said "3 plays" while songs three lines below said
    /// "3×". The long form stays for VoiceOver.
    private func playCount(_ count: Int) -> some View {
        Text("\(count)×")
            .font(.meta)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text("^[\(count) play](inflect: true)"))
    }

    /// `Divider().background(_:)` does not tint a divider, so the intended color never
    /// rendered here. A hairline rectangle does — and it starts at the text leading edge so it
    /// never runs under the rank or the artwork.
    private func hairline(leading: CGFloat) -> some View {
        Rectangle()
            .fill(Theme.separator)
            .frame(height: 0.5)
            .padding(.leading, leading)
    }

    private func formattedDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }
}
