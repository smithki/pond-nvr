// The filters' chips, the Timeline's and Events' alike: a kind of event (or what's new, or quieted) with how many,
// on or off at a click. One chip and one row for both, so they look, count and come and go the same way:
//  - A count that changes rolls to its new number as a ticker does, the chip's width and the chips after it following
//    on the same clock, whatever the change came in (a camera chosen, events seen as they're looked at: none of them
//    in an animation of its own).
//  - A chip going is drawn in toward its own middle as it blurs and fades (its glass dissolving as glass does when
//    it's taken away, the system's materialize); only then do the others slide over to close its place. One coming is
//    the same the other way: its place made, then it grows from its middle into focus. Several at once go together,
//    then one slide.
//  - Nothing's ever over anything else: a name coming (the row gone to a layout with room for names) shows as far as
//    its own room's opened.
import SwiftUI

/// A filter's chip: its mark, name and count on glass, tinted while it's on.
struct FilterChip: View {
    struct Item: Identifiable, Equatable {
        enum Mark: Equatable {
            case symbol(String)
            /// A dot (what's new).
            case dot
        }

        let id: String
        var mark: Mark
        var title: String
        /// Its name shows (not only its mark and count).
        var titled = true
        var count: Int
        var on: Bool
        /// Its mark's in its colour (a kind's, while it's on; what's new, while there's any).
        var lit: Bool
        var tint: Color
        /// How much of it shows while it's off.
        var off = 0.55
        var help: String
    }

    let item: Item
    /// Drawn in toward its middle, its words out of focus: where it goes to as it leaves, and comes from. (By its
    /// glass's own shape, and its words from inside it: a scale, a blur or a fade put on it from outside is nothing to
    /// glass, nor to the words on it. A still picture of it in its place, to scale instead, couldn't be told from it
    /// by its words, but by its glass: flatter and darker, its edge's light gone, in the one frame.)
    var small = false
    let action: () -> Void

    /// How far in it's drawn.
    static let drawnIn = 0.72

    /// A count rolls to a new number, and the chips' widths and places follow, on this;
    static let roll = Animation.snappy(duration: 0.35)
    /// which has all but got there after this long.
    static let rolled = 0.3
    /// A chip going is drawn in, blurs and fades over this long, in its place, which closes then (the others sliding
    /// over, as they `roll`). One coming is the same the other way round: its place made, then it grows into focus.
    static let fade = Animation.smooth(duration: 0.25)
    static let faded = 0.22
    static let placed = 0.25
    /// Its glass begins to dissolve this long after it starts in (and one coming starts out this long after its glass
    /// begins to form): put in or taken out already drawn in, it'd be that size the whole way.
    static let lead = 0.05

    var body: some View {
        Button(action: action) {
            Words(item: item)
                .scaleEffect(small ? Self.drawnIn : 1)
                .blur(radius: small ? 4 : 0)
                .opacity(small ? 0 : item.on ? 1 : item.off)
                // (Its words never out of it: its name coming, as the row goes from one layout to another, shows as
                // far as the chip's grown.)
                .clipShape(Capsule())
                // The whole chip, not just its words.
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(item.on ? .regular.tint(item.tint.opacity(0.25)).interactive() : .regular.interactive(),
                     in: Capsule().scale(small ? Self.drawnIn : 1))
        // (Its glass comes and goes where it is: left to itself, going, it ran into the chip beside it.)
        .glassEffectTransition(.materialize)
        .help(item.help)
    }

    /// A chip's words, with the room round them: its mark, its name, and its count, which rolls to a new number.
    struct Words: View {
        let item: Item

        var body: some View {
            HStack(spacing: 0) {
                switch item.mark {
                case let .symbol(name): Image(systemName: name).foregroundStyle(item.lit ? item.tint : .secondary)
                case .dot: Circle().fill(item.lit ? item.tint : .secondary).frame(width: 7, height: 7)
                }
                // Its name, shown or not, by the room it has: coming, it shows as far as its room's opened, the count
                // moving on ahead of it (faded in where it'd be, it lay over the count till that had moved).
                Text(item.title).fixedSize().padding(.leading, 6)
                    .frame(width: item.titled ? nil : 0, alignment: .leading)
                    .clipped()
                Text("\(item.count)").monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(item.count)))
                    .padding(.leading, 6)
            }
            .font(.callout)
            .padding(.horizontal, item.titled ? 10 : 8)
            .padding(.vertical, 5)
        }
    }
}

/// A button among the chips, in glass as theirs. Its words stay in it while it's resized: the system's glass button
/// takes its new width at once, and its words lay over the chip beside it while the row was still making room for them.
struct ChipButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder var label: Label

    var body: some View {
        Button(action: action) {
            ZStack { label }
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// A row of filters' chips: those always there (`lead`), what's `between` them and the rest, and those that come and
/// go (`chips`: the kinds there are events of).
struct FilterChipRow<Between: View>: View {
    var lead: [FilterChip.Item] = []
    let chips: [FilterChip.Item]
    var spacing = 8.0
    /// Waited for before chips come or go (the Timeline's: for its lanes' panel, whose height moves the row, to be
    /// still), so they change where they stay.
    var still: (@MainActor () async -> Void)?
    /// Its chips' counts roll and its chips come and go over time; or (a copy unseen, measured for the room the row
    /// needs) each at once, when the one that's seen does.
    var moves = true
    /// Its chips' glass is one glass (the Timeline's, as it was); or each chip's its own (Events', as it was).
    var merges = false
    /// A chip clicked (its id).
    let toggle: (String) -> Void
    @ViewBuilder var between: Between

    /// The chips with a place in the row (their ids): the kinds as of when the row last settled.
    @State private var places: [String]?
    /// Each chip as it last was: one on its way out keeps what it showed (its count, not "0" for its last moments).
    /// (Not watched: kept up as the row's drawn.)
    @State private var last = Last()

    final class Last { var items: [String: FilterChip.Item] = [:] }
    /// Of those, the ones not there to see: gone, their places not yet closed; or not yet come into the places made
    /// for them.
    @State private var away: Set<String> = []
    /// Those drawn in toward their middles (`FilterChip.small`): on their way out, or not yet grown into their places.
    @State private var small: Set<String> = []

    var body: some View {
        for chip in chips { last.items[chip.id] = chip }
        let shown = (places ?? chips.map(\.id)).compactMap { last.items[$0] }
        return Group {
            if moves, merges {
                GlassEffectContainer(spacing: 8) { row(shown) }
            } else {
                row(shown)
            }
        }
        .fixedSize()
        // (Counts, and names shown or not, as the bar has room: what follows them slides on the same clock.)
        .animation(moves ? FilterChip.roll : nil, value: (lead + shown).map(\.count) + chips.map(\.count))
        .animation(moves ? FilterChip.roll : nil, value: (lead + shown).map(\.titled))
        .task(id: chips.map(\.id)) {
            let ids = chips.map(\.id)
            guard let kept = places else { return places = ids }
            guard kept != ids || !away.isEmpty || !small.isEmpty else { return }
            let changed = ContinuousClock.now
            await still?()
            guard !Task.isCancelled else { return }
            let going = Set(kept).subtracting(ids)
            // (One on its way out that's wanted after all grows back.)
            withAnimation(moves ? FilterChip.fade : nil) { small.formIntersection(away.union(going)) }
            // Those going are drawn in toward their middles, blurring and fading, in their places (once the others'
            // counts, changed with them, have rolled to their new widths: their places are still too);
            if !going.isSubset(of: away) {
                try? await Task.sleep(until: changed + .seconds(FilterChip.rolled))
                guard !Task.isCancelled else { return }
                withAnimation(moves ? FilterChip.fade : nil) { small.formUnion(going) }
                try? await Task.sleep(for: .seconds(FilterChip.lead))
                guard !Task.isCancelled else { return }
                withAnimation(moves ? FilterChip.fade : nil) { away.formUnion(going) }
                try? await Task.sleep(for: .seconds(FilterChip.faded))
                guard !Task.isCancelled else { return }
            }
            // then their places close, and places open for those coming (away till they're made), the rest sliding
            // over;
            if kept != ids {
                away = away.subtracting(going).union(Set(ids).subtracting(kept))
                small = away
                withAnimation(moves ? FilterChip.roll : nil) { places = ids }
                try? await Task.sleep(for: .seconds(FilterChip.placed))
                guard !Task.isCancelled else { return }
            }
            // and those coming grow from their middles into focus in theirs.
            withAnimation(moves ? FilterChip.fade : nil) { away = [] }
            try? await Task.sleep(for: .seconds(FilterChip.lead))
            guard !Task.isCancelled else { return }
            withAnimation(moves ? FilterChip.fade : nil) { small = [] }
        }
    }
}

extension FilterChipRow {
    func row(_ shown: [FilterChip.Item]) -> some View {
        HStack(spacing: spacing) {
            ForEach(lead) { item in
                if moves { FilterChip(item: item) { toggle(item.id) } } else { FilterChip.Words(item: item) }
            }
            between
            ForEach(shown) { item in
                // The chip in its place; or, while it's away (or the row's only measured), its place alone: its words,
                // unseen, with no glass. Put in and taken out there, the chip's glass forms and dissolves by itself.
                ZStack {
                    if moves, !away.contains(item.id) {
                        FilterChip(item: item, small: small.contains(item.id)) { toggle(item.id) }
                            .transition(.opacity)
                    } else {
                        FilterChip.Words(item: item).hidden()
                            .transition(.identity)
                    }
                }
                // (Its place opens and closes unseen: the chip's away then.)
                .transition(.identity)
            }
        }
    }
}

extension FilterChipRow where Between == EmptyView {
    init(chips: [FilterChip.Item], spacing: Double = 8, still: (@MainActor () async -> Void)? = nil, merges: Bool = false,
         toggle: @escaping (String) -> Void) {
        self.init(chips: chips, spacing: spacing, still: still, merges: merges, toggle: toggle) { EmptyView() }
    }
}
