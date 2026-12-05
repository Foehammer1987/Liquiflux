import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';

import '../../platform.dart';
import '../../services/links.dart';
import '../common.dart';
import '../nav.dart';
import '../spoiler.dart';
import '../tv_focus.dart';

/// The one detail layout for every title, in Plex or not: art, facts, ratings, actions,
/// then Cast & Crew, Extras and whatever [sections] the page adds.
class TitleDetailView extends StatefulWidget {
  const TitleDetailView({
    super.key,
    required this.detail,
    required this.actions,
    this.status,
    this.artProgress,
    this.artCaption,
    this.sections = const [],
    this.moreSections = const [],
    this.onPlayExtra,
    this.blurArt = false,
    this.hideSummary = false,
  });

  final TitleDetail detail;
  final List<Widget> actions;

  /// Request progress, shown under the actions.
  final Widget? status;
  final double? artProgress;
  final String? artCaption;

  /// Right under the hero (Episodes, Seasons).
  final List<Widget> sections;

  /// After Cast & Crew and Extras (More Like This, Recommendations).
  final List<Widget> moreSections;
  final void Function(PlexItem extra)? onPlayExtra;

  /// An unwatched episode with spoilers hidden: its still is blurred and its story held back.
  final bool blurArt;
  final bool hideSummary;

  @override
  State<TitleDetailView> createState() => _TitleDetailViewState();
}

class _TitleDetailViewState extends State<TitleDetailView> {
  BackdropController? _backdrop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _backdrop ??= BackdropScope.maybeOf(context);
    _syncBackdrop();
  }

  @override
  void didUpdateWidget(TitleDetailView old) {
    super.didUpdateWidget(old);
    if (old.detail.backdropUrl != widget.detail.backdropUrl) _syncBackdrop();
  }

  void _syncBackdrop() {
    final url = widget.detail.backdropUrl ?? widget.detail.posterUrl;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _backdrop?.set(this, url);
    });
  }

  @override
  void dispose() {
    final b = _backdrop;
    scheduleMicrotask(() => b?.clear(this));
    super.dispose();
  }

  void _openCredit(Credit cr) => ShellNav.of(context).push(PersonDest(name: cr.name, plexTagId: cr.plexTagId, tmdbId: cr.tmdbId, photoUrl: cr.photoUrl));

  void _openExtra(Extra e) {
    if (e.plexItem != null) {
      widget.onPlayExtra?.call(e.plexItem!);
    } else if (e.url != null) {
      openExternal(e.url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;
    final credits = [...d.cast, ...d.crew];
    // Online extras open in a browser, which a Samsung TV build doesn't use.
    final extras = [for (final e in d.extras) if (e.plexItem != null || canOpenLinks) e];
    final rows = <Widget>[
        ...widget.sections,
        if (credits.isNotEmpty)
          ConsolePanel(
            title: 'Cast & Crew',
            meta: muted(context, '${credits.length}'),
            padding: const EdgeInsets.fromLTRB(Space.space2, Space.space2, Space.space2, Space.space3),
            child: PosterRow(
              itemWidth: 112,
              children: [for (final cr in credits) CreditAvatar(credit: cr, onTap: () => _openCredit(cr))],
            ),
          ),
        if (extras.isNotEmpty)
          ConsolePanel(
            title: 'Extras',
            meta: muted(context, '${extras.length}'),
            padding: const EdgeInsets.fromLTRB(Space.space2, Space.space2, Space.space2, Space.space3),
            child: PosterRow(
              itemWidth: 240,
              children: [
                for (final e in extras)
                  PosterCard(
                    title: e.title,
                    subtitle: [e.kind, if (e.durationMs != null) formatDuration(e.durationMs), if (e.url != null && e.plexItem == null) 'YouTube'].where((s) => s.isNotEmpty).join(' · '),
                    imageUrl: e.imageUrl,
                    wide: true,
                    overlayIcon: LucideIcons.play,
                    onTap: () => _openExtra(e),
                  ),
              ],
            ),
          ),
        ...widget.moreSections,
    ];
    if (context.fx.glass) return _GlassLayout(view: widget, rows: rows);
    return PageBody(
      padding: const EdgeInsets.fromLTRB(Space.space6, Space.space3, Space.space6, Space.space8),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ConsoleButton(label: 'Back', icon: LucideIcons.chevronLeft, kind: ButtonKind.tertiary, onPressed: ShellNav.of(context).back),
        ),
        _Hero(view: widget),
        ...rows,
      ],
    );
  }
}

/// Frosted Glass: the title's art as a full-width banner from the top edge (like Home's
/// spotlight) with the name, facts, scores and Play over it, then open rows, no boxes.
class _GlassLayout extends StatelessWidget {
  const _GlassLayout({required this.view, required this.rows});
  final TitleDetailView view;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final d = view.detail;
    final compact = ConsoleDensity.compactOf(context);
    final screen = MediaQuery.sizeOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shadow = dark ? const [Shadow(color: Color(0xAA000000), blurRadius: 18, offset: Offset(0, 2))] : null;
    // The shell's floating search strip sits over the top of the banner.
    final top = pageTop(context);
    return LayoutBuilder(
      builder: (context, box) {
        final inset = compact ? 16.0 : 48.0;
        // A phone held upright: the poster down the screen; otherwise the 16:9 backdrop.
        final portrait = box.maxWidth < 600 && screen.height > screen.width;
        final wide = box.maxWidth >= 900;
        // A phone on its side: a shorter banner with Play in it, above the bottom bar.
        final sideways = compact && !portrait;
        final bannerH = (portrait
                ? min(box.maxWidth * 1.3, screen.height * 0.7)
                : sideways
                ? screen.height * 0.64
                : (screen.height * 0.72).clamp(360.0, 760.0))
            .roundToDouble();
        // Play and the other buttons sit in the banner unless the phone is upright.
        final actionsInBanner = !portrait;
        final art = portrait && !d.landscape ? (d.posterUrl ?? d.backdropUrl) : (d.backdropUrl ?? d.posterUrl);
        final align = portrait ? CrossAxisAlignment.center : CrossAxisAlignment.start;
        final textAlign = portrait ? TextAlign.center : TextAlign.start;
        // Shade behind the text: dark in the dark theme, light in the light one.
        final scrim = dark ? Colors.black : c.surface000;

        final name = Text(
          d.title,
          textAlign: textAlign,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: ConsoleText.display.copyWith(fontSize: portrait ? 34 : (sideways ? 26 : (wide ? 52 : 40)), height: 1.05, fontWeight: FontWeight.w800, letterSpacing: -0.8, color: c.text100, shadows: shadow),
        );
        final metaText = ConsoleText.bodyStrong.copyWith(color: c.text100.withValues(alpha: 0.9), shadows: shadow);
        final meta = [
          ...d.metaLine,
          if (d.genres.isNotEmpty) d.genres.take(2).join(', '),
        ];
        final buttons = portrait ? _PhoneActions(view.actions) : Wrap(spacing: Space.space2, runSpacing: Space.space2, crossAxisAlignment: WrapCrossAlignment.center, children: view.actions);
        final overlay = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: align,
          children: [
            // A logo is usually white: in the light theme the name reads better.
            if (d.logoUrl != null && dark)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: portrait ? 110 : (sideways ? 56 : (wide ? 150 : 110)), maxWidth: portrait ? box.maxWidth - inset * 2 : 460),
                child: ArtImage(d.logoUrl!, fit: BoxFit.contain, alignment: portrait ? Alignment.bottomCenter : Alignment.bottomLeft, errorBuilder: (_, _, _) => name),
              )
            else
              name,
            if (d.subtitle != null) ...[const SizedBox(height: Space.space2), Text(d.subtitle!, textAlign: textAlign, style: ConsoleText.titleLg.copyWith(color: c.text100, shadows: shadow))],
            if (d.eyebrow != null) ...[const SizedBox(height: Space.space1), Text(d.eyebrow!, textAlign: textAlign, style: metaText)],
            const SizedBox(height: Space.space3),
            Wrap(
              alignment: portrait ? WrapAlignment.center : WrapAlignment.start,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.space3,
              runSpacing: Space.space1,
              children: [
                for (final m in meta) Text(m, style: metaText),
                if (d.contentRating != null && d.contentRating!.isNotEmpty) RatingTag(d.contentRating!),
              ],
            ),
            if (d.scores.isNotEmpty) ...[
              const SizedBox(height: Space.space2),
              Wrap(
                alignment: portrait ? WrapAlignment.center : WrapAlignment.start,
                spacing: Space.space1,
                runSpacing: Space.space1,
                // Links on phones, tablets and computers only: never a focus stop on a TV.
                children: [for (final s in d.scores) ScoreChip(s, onTap: canOpenLinks && !isTv && scoreUrl(d, s) != null ? () => openExternal(scoreUrl(d, s)) : null)],
              ),
            ],
            if (actionsInBanner) ...[SizedBox(height: sideways ? Space.space2 : Space.space4), buttons],
          ],
        );

        final banner = Stack(
          alignment: AlignmentDirectional.bottomStart,
          children: [
            // The art and its shades fade out at the bottom into the page's own backdrop, so
            // the banner has no edge.
            Positioned.fill(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white, Colors.white, Colors.transparent],
                  stops: [0, 0.55, 0.97],
                ).createShader(r),
                // ShaderMask leaves anything outside its rect unmasked: at a fractional scroll
                // offset the last pixel row would show as a dark line, so keep 2 px clear there.
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (art != null)
                        ImageFiltered(
                          enabled: view.blurArt && art == d.posterUrl,
                          imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                          child: ArtImage(art, fit: BoxFit.cover, alignment: Alignment.topCenter, errorBuilder: (_, _, _) => const SizedBox()),
                        ),
                      // Darker towards the text, and under the search strip at the top.
                      if (!portrait)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [scrim.withValues(alpha: 0.75), scrim.withValues(alpha: 0)], stops: const [0, 0.65]),
                          ),
                        ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [scrim.withValues(alpha: 0.5), scrim.withValues(alpha: 0), scrim.withValues(alpha: 0), scrim.withValues(alpha: 0.6)],
                            stops: const [0, 0.18, 0.5, 1],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // At least [bannerH] tall, taller when the name, facts and buttons need more room
            // below the search strip and Back (a clear logo on a phone on its side ran over both).
            // On its side Back sits at the right, beside the text, so Play stays above the bottom bar.
            SizedBox(width: double.infinity, height: bannerH),
            Padding(
              padding: EdgeInsets.fromLTRB(inset, top + (sideways ? 0 : Sizes.controlSm + Space.space2), portrait ? inset : max(inset, box.maxWidth * (wide ? 0.45 : 0.3)), Space.space4),
              child: SizedBox(width: double.infinity, child: overlay),
            ),
            Positioned(
              left: sideways ? null : (compact ? Space.space2 : inset - Space.space3),
              right: sideways ? inset : null,
              top: top,
              // A filled button: plain link text was lost on bright art.
              child: ConsoleButton(label: 'Back', icon: LucideIcons.chevronLeft, kind: ButtonKind.secondary, size: ButtonSize.sm, onPressed: ShellNav.of(context).back),
            ),
          ],
        );

        final left = view.artCaption;
        final under = Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Column(
            crossAxisAlignment: align,
            children: [
              if (view.artProgress != null && view.artProgress! > 0) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(value: view.artProgress, minHeight: 4, backgroundColor: c.text100.withValues(alpha: 0.2), color: c.primary),
                        ),
                      ),
                      if (left != null) ...[const SizedBox(width: Space.space3), Text(left, style: ConsoleText.small.copyWith(color: c.text200))],
                    ],
                  ),
                ),
                const SizedBox(height: Space.space3),
              ],
              if (!actionsInBanner) buttons,
              if (view.status != null) ...[const SizedBox(height: Space.space3), ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: view.status)],
              Align(alignment: Alignment.centerLeft, child: _About(view: view)),
            ],
          ),
        );

        return OpenPanels(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: Space.space8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                banner,
                under,
                for (final r in rows) ...[
                  SizedBox(height: compact ? Space.space5 : Space.space6),
                  Padding(padding: EdgeInsets.symmetric(horizontal: inset - Space.space2), child: r),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Tagline, story and the fact tables, under the banner.
class _About extends StatelessWidget {
  const _About({required this.view});
  final TitleDetailView view;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final d = view.detail;
    final (factRows, trackRows) = _rows(d, c);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if ((d.tagline ?? '').isNotEmpty) ...[
          const SizedBox(height: Space.space5),
          Text(d.tagline!, style: ConsoleText.bodyStrong.copyWith(fontStyle: FontStyle.italic, color: c.text100)),
        ],
        if ((d.summary ?? '').isNotEmpty) ...[
          SizedBox(height: (d.tagline ?? '').isNotEmpty ? Space.space2 : Space.space5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SpoilerText(hide: view.hideSummary, style: ConsoleText.body, builder: (_) => ExpandableText(d.summary!)),
          ),
        ],
        if (factRows.isNotEmpty || trackRows.isNotEmpty) ...[
          const SizedBox(height: Space.space5),
          Wrap(
            spacing: Space.space8,
            runSpacing: Space.space3,
            children: [
              if (factRows.isNotEmpty) SizedBox(width: 380, child: FactTable(rows: factRows)),
              if (trackRows.isNotEmpty) SizedBox(width: 400, child: FactTable(rows: trackRows, labelWidth: 80)),
            ],
          ),
        ],
      ],
    );
  }
}

/// The "Directed by…" rows and the Video / Audio / Subtitles / File rows.
(List<(String, Widget)>, List<(String, Widget)>) _rows(TitleDetail d, ConsoleColors c) {
  final t = d.tracks;
  return (
    [for (final (k, v) in d.facts) (k, Text(v)), if (d.released != null && d.kind == TitleKind.show) ('First Aired', Text(formatDate(d.released!)))],
    [
      if (t?.video != null) ('Video', Text(t!.video!)),
      if (t?.audio != null) ('Audio', Text(t!.audioTracks > 1 ? '${t.audio}  ·  ${t.audioTracks - 1} more' : t.audio!)),
      if (t != null && t.subtitles.isNotEmpty) ('Subtitles', Text(t.subtitles.length > 3 ? '${t.subtitles.take(3).join(', ')} and ${t.subtitles.length - 3} more' : t.subtitles.join(', '))),
      if (t?.file != null) ('File', Text(t!.file!, style: ConsoleText.data.copyWith(fontSize: 11, color: c.text100))),
    ],
  );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.view});
  final TitleDetailView view;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final d = view.detail;
    final hero = LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 720;
          // A phone on its side: too narrow for the wide layout, too short for the poster
          // above the title (it filled the screen). A smaller poster beside the details.
          final sideways = narrow && box.maxWidth >= 440 && MediaQuery.sizeOf(context).height < 500;
          final art = ArtFrame(
            url: d.posterUrl,
            width: sideways ? (d.landscape ? 220 : 132) : d.landscape ? (narrow ? 280 : 340) : (narrow ? 160 : 230),
            landscape: d.landscape,
            progress: view.artProgress,
            caption: view.artCaption,
            fallback: d.title,
            blur: view.blurArt,
          );
          final dot = Text('·', style: ConsoleText.body.copyWith(color: c.text300));
          final meta = [
            if (d.contentRating != null && d.contentRating!.isNotEmpty) RatingTag(d.contentRating!),
            for (final (i, m) in d.metaLine.indexed) ...[if (i > 0) dot, Text(m, style: ConsoleText.body.copyWith(color: c.text200))],
          ];
          final (factRows, trackRows) = _rows(d, c);
          final scores = d.scores.isEmpty && d.genres.isEmpty
              ? null
              : Wrap(
                  spacing: Space.space2,
                  runSpacing: Space.space2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final s in d.scores) ScoreChip(s, onTap: canOpenLinks && !isTv && scoreUrl(d, s) != null ? () => openExternal(scoreUrl(d, s)) : null),
                    if (d.scores.isNotEmpty && d.genres.isNotEmpty) const SizedBox(width: Space.space1),
                    for (final g in d.genres.take(4)) ConsoleBadge(g),
                  ],
                );
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                d.title,
                style: ConsoleText.display.copyWith(fontSize: narrow ? 24 : 30, height: 1.2, color: c.text100),
              ),
              if (d.subtitle != null) ...[const SizedBox(height: Space.space1), Text(d.subtitle!, style: ConsoleText.titleLg.copyWith(color: c.text100.withValues(alpha: 0.86)))],
              if (d.eyebrow != null) ...[const SizedBox(height: Space.space2), Text(d.eyebrow!, style: ConsoleText.body.copyWith(color: c.text200))],
              if (meta.isNotEmpty) ...[const SizedBox(height: Space.space2), Wrap(spacing: Space.space2, runSpacing: Space.space1, crossAxisAlignment: WrapCrossAlignment.center, children: meta)],
              // A phone on its side: Play and the other buttons straight under the title, so
              // they show above the bottom bar without scrolling; scores and genres after them.
              if (scores != null && !sideways) ...[const SizedBox(height: Space.space3), scores],
              SizedBox(height: sideways ? Space.space3 : Space.space5),
              // The same rule as the Glass banner: a phone held upright.
              if (box.maxWidth < 600 && MediaQuery.sizeOf(context).height > MediaQuery.sizeOf(context).width)
                _PhoneActions(view.actions)
              else
                Wrap(spacing: Space.space2, runSpacing: Space.space2, crossAxisAlignment: WrapCrossAlignment.center, children: view.actions),
              if (view.status != null) ...[const SizedBox(height: Space.space3), ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: view.status)],
              if (scores != null && sideways) ...[const SizedBox(height: Space.space4), scores],
              if ((d.tagline ?? '').isNotEmpty) ...[
                const SizedBox(height: Space.space5),
                Text(
                  d.tagline!,
                  style: ConsoleText.bodyStrong.copyWith(fontStyle: FontStyle.italic, color: c.text100),
                ),
              ],
              if ((d.summary ?? '').isNotEmpty) ...[
                SizedBox(height: (d.tagline ?? '').isNotEmpty ? Space.space2 : Space.space5),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: SpoilerText(hide: view.hideSummary, style: ConsoleText.body, builder: (_) => ExpandableText(d.summary!)),
                ),
              ],
              if (factRows.isNotEmpty || trackRows.isNotEmpty) ...[
                const SizedBox(height: Space.space5),
                Wrap(
                  spacing: Space.space8,
                  runSpacing: Space.space3,
                  children: [
                    if (factRows.isNotEmpty) SizedBox(width: 380, child: FactTable(rows: factRows)),
                    if (trackRows.isNotEmpty) SizedBox(width: 400, child: FactTable(rows: trackRows, labelWidth: 80)),
                  ],
                ),
              ],
            ],
          );
          if (sideways) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                art,
                const SizedBox(width: Space.space5),
                Expanded(child: body),
              ],
            );
          }
          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                art,
                const SizedBox(height: Space.space5),
                body,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              art,
              const SizedBox(width: Space.space8),
              Expanded(child: body),
            ],
          );
        },
      );
    return GlassSurface(padding: const EdgeInsets.all(Space.space6), elevation: 1.5, child: hero);
  }
}

/// A phone held upright: Play (and any other worded button) across the screen, then the round
/// buttons in one row, each with a one-word name under it (they wrapped, leaving one alone).
class _PhoneActions extends StatelessWidget {
  const _PhoneActions(this.actions);
  final List<Widget> actions;

  static bool _round(Widget w) => w is ConsoleButton && w.iconOnly;

  /// The label's last word, but "Restart" for "Play from Start" and the same "Watched" either way.
  static String _word(String label) => switch (label) {
    'Play from Start' => 'Restart',
    'Mark as Watched' || 'Mark as Unwatched' => 'Watched',
    _ => label.split(' ').last,
  };

  @override
  Widget build(BuildContext context) {
    final round = [for (final a in actions) if (_round(a)) a as ConsoleButton];
    final style = ConsoleText.caption.copyWith(color: context.c.text200);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final a in actions)
          if (!_round(a))
            Padding(
              padding: const EdgeInsets.only(bottom: Space.space3),
              child: switch (a) {
                ConsoleButton() => a.expanded(),
                MainAction(child: final ConsoleButton b) => MainAction(child: b.expanded()),
                _ => a,
              },
            ),
        if (round.isNotEmpty)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final b in round)
                Expanded(
                  child: Column(
                    children: [
                      b,
                      const SizedBox(height: Space.space1),
                      // The word taps like its button; a screen reader already hears the button's label.
                      // Huge text sizes: the word is cut short rather than pushing the row wider.
                      ExcludeSemantics(
                        child: GestureDetector(
                          onTap: b.onPressed,
                          child: Text(_word(b.label), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: style),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
