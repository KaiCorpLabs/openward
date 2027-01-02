import 'package:flutter/material.dart';

import 'focus_ring.dart';
import 'tokens.dart';
import 'vigia_art.dart';
import 'vigia_icon.dart';
import 'widgets.dart';

export 'vigia_icon.dart';

enum VigiaTone { primary, outline, quiet, soft, link, onPhoto, overPhoto }

/// Shared desktop actions. Sizes here are minima: the controls expand
/// with the text and use Material's keyboard, focus and disabled semantics.
class VigiaButton extends StatelessWidget {
  const VigiaButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.after,
    this.tone = VigiaTone.outline,
    this.small = false,
    this.wrap = false,
    this.tooltip,
  });

  final String label;
  final VoidCallback? onPressed;
  final Glyph? icon;
  final Glyph? after;
  final VigiaTone tone;
  final bool small;
  final bool wrap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final (ink, fill, line) = switch (tone) {
      VigiaTone.primary => (c.onPrimary, c.primary, null),
      VigiaTone.outline => (c.text, c.raised, c.outline),
      VigiaTone.soft => (c.accentText, c.accentSoft, null),
      VigiaTone.quiet => (c.textMuted, c.surface.withValues(alpha: 0), null),
      VigiaTone.link => (c.accentText, c.surface.withValues(alpha: 0), null),
      VigiaTone.onPhoto => (VigiaArt.pine, VigiaArt.mint, null),
      VigiaTone.overPhoto => (
        VigiaArt.snow,
        Color.alphaBlend(VigiaArt.cloud.withValues(alpha: .1), VigiaArt.night),
        VigiaArt.cloud.withValues(alpha: .5),
      ),
    };
    final flat = tone == VigiaTone.link || tone == VigiaTone.quiet;
    final pad = flat ? OwSpace.s4 : (small ? OwSpace.s6 : OwSpace.s8);
    final button = TextButton(
      onPressed: onPressed,
      style:
          TextButton.styleFrom(
            foregroundColor: ink,
            backgroundColor: fill,
            disabledBackgroundColor: c.sunken,
            disabledForegroundColor: c.textSubtle,
            minimumSize: Size(
              OwSize.control(0),
              OwSize.control(small ? OwSpace.s16 : 40),
            ),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.standard,
            padding: EdgeInsets.symmetric(
              horizontal: pad,
              vertical: small ? OwSpace.s3 : OwSpace.s4,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(ow.shape.control),
            ),
            textStyle: TextStyle(
              fontFamily: ow.fonts.ui,
              fontSize: small ? OwText.body : OwText.lead,
              fontWeight: tone == VigiaTone.primary || tone == VigiaTone.onPhoto
                  ? OwWeight.strong
                  : OwWeight.medium,
            ),
          ).copyWith(
            side: ringedSide(
              c,
              side: line == null ? BorderSide.none : BorderSide(color: line),
              fill: fill,
            ),
          ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[
            VigiaIcon(icon!, size: small ? OwIcon.normal : OwIcon.large),
            const SizedBox(width: OwSpace.s4),
          ],
          Flexible(
            child: Text(
              label,
              overflow: wrap ? TextOverflow.visible : TextOverflow.ellipsis,
              maxLines: wrap ? null : 1,
              textAlign: TextAlign.center,
            ),
          ),
          if (after != null) ...[
            const SizedBox(width: OwSpace.s4),
            VigiaIcon(after!, size: small ? OwIcon.normal : OwIcon.large),
          ],
        ],
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

class VigiaAction extends StatelessWidget {
  const VigiaAction(
    this.icon,
    this.label, {
    super.key,
    required this.onPressed,
    this.selected = false,
    this.outlined = false,
    this.filled = false,
    this.color,
    this.size = OwSpace.s16,
    this.iconSize = OwIcon.large,
    this.photo = false,
    this.focusNode,
  });

  final Glyph icon;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;
  final bool outlined;
  final bool filled;
  final bool photo;
  final FocusNode? focusNode;
  final Color? color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final fill = photo
        ? VigiaArt.night.withValues(alpha: .78)
        : selected
        ? c.accentSoft
        : outlined
        ? c.raised
        : c.window.withValues(alpha: 0);
    final ink =
        color ??
        (photo
            ? VigiaArt.snow
            : selected
            ? c.accentText
            : c.textMuted);
    return IconButton(
      focusNode: focusNode,
      tooltip: label,
      onPressed: onPressed,
      icon: VigiaIcon(
        icon,
        size: iconSize,
        filled: filled,
        semanticLabel: label,
      ),
      style:
          IconButton.styleFrom(
            foregroundColor: ink,
            backgroundColor: fill,
            hoverColor: ink.withValues(alpha: .10),
            minimumSize: Size.square(OwSize.control(size)),
            visualDensity: VisualDensity.standard,
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(ow.shape.control),
            ),
          ).copyWith(
            side: ringedSide(
              c,
              side: outlined ? BorderSide(color: c.outline) : BorderSide.none,
              fill: fill,
            ),
          ),
    );
  }
}

/// Consistent pointer, secondary click, Enter, focus ring and selected
/// semantics for navigation, host cards, and the inspector.
class VigiaTile extends StatelessWidget {
  const VigiaTile({
    super.key,
    required this.child,
    required this.onTap,
    this.onSecondaryTapDown,
    this.onTapDown,
    this.onTapCancel,
    this.semanticTap,
    this.onFocusChange,
    this.onDoubleTap,
    this.focusNode,
    this.selected,
    this.color,
    this.radius,
    this.border,
    this.padding = EdgeInsets.zero,
    this.tooltip,
    this.clip = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final GestureTapDownCallback? onTapDown;
  final GestureTapCancelCallback? onTapCancel;
  final VoidCallback? semanticTap;
  final ValueChanged<bool>? onFocusChange;
  final VoidCallback? onDoubleTap;
  final FocusNode? focusNode;
  final bool? selected;
  final Color? color;
  final double? radius;
  final Color? border;
  final EdgeInsets padding;
  final String? tooltip;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final r = radius ?? ow.shape.row;
    final corners = BorderRadius.circular(r);
    final button = Semantics(
      button: onTap != null,
      onTap: semanticTap,
      selected: selected,
      child: FocusOutline(
        radius: r,
        child: Material(
          color:
              color ??
              (selected == true ? c.accentSoft : c.window.withValues(alpha: 0)),
          shape: RoundedRectangleBorder(
            borderRadius: corners,
            side: border == null ? BorderSide.none : BorderSide(color: border!),
          ),
          animationDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : OwMotion.fast,
          clipBehavior: clip ? Clip.antiAlias : Clip.none,
          child: InkWell(
            borderRadius: corners,
            focusNode: focusNode,
            onFocusChange: onFocusChange,
            hoverColor: c.text.withValues(alpha: .052),
            focusColor: c.accent.withValues(alpha: .055),
            highlightColor: c.accent.withValues(alpha: .095),
            splashFactory: NoSplash.splashFactory,
            onTap: onTap,
            onTapDown: onTapDown,
            onTapCancel: onTapCancel,
            excludeFromSemantics: semanticTap != null,
            onSecondaryTapDown: onSecondaryTapDown,
            onDoubleTap: onDoubleTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
    return tooltip == null
        ? button
        : Tooltip(message: tooltip!, excludeFromSemantics: true, child: button);
  }
}

class VigiaHeading extends StatelessWidget {
  const VigiaHeading(
    this.title, {
    super.key,
    this.action,
    this.section = false,
  });

  final String title;
  final Widget? action;
  final bool section;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth < 500 * MediaQuery.textScalerOf(context).scale(1);
        final size = section
            ? OwText.section
            : (compact ? OwText.display : OwText.desktopPage);
        final translate = MediaQuery.textScalerOf(context).scale(size);
        final heading = Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              fontFamily: ow.fonts.display ?? ow.fonts.ui,
              fontSize: size,
              color: ow.colors.text,
              fontWeight: OwWeight.strong,
              letterSpacing: -size * .036,
              height: 1.15,
            ),
          ),
        );
        if (action == null) return heading;
        if (box.maxWidth < (section ? 285 : 460) * (translate / size)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              const SizedBox(height: OwSpace.s4),
              action!,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: heading),
            const SizedBox(width: OwSpace.s4),
            Flexible(
              flex: 2,
              fit: FlexFit.loose,
              child: Align(alignment: Alignment.centerRight, child: action!),
            ),
          ],
        );
      },
    );
  }
}

EdgeInsets vigiaPagePadding(double width) {
  final side = width < 560
      ? OwSpace.s8
      : width < 890
      ? OwSpace.s12
      : OwSpace.s18;
  return EdgeInsets.fromLTRB(
    side,
    width < 560 ? OwSpace.s8 : OwSpace.s14,
    side,
    OwSpace.s12,
  );
}

class VigiaDot extends StatelessWidget {
  const VigiaDot({
    super.key,
    this.color,
    this.size = OwSpace.s4,
    this.halo = false,
  });
  final Color? color;
  final double size;
  final bool halo;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? context.ow.colors.accent;
    return Container(
      padding: halo ? const EdgeInsets.all(OwSpace.s1) : EdgeInsets.zero,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: ink.withValues(alpha: .22),
      ),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: ink, shape: BoxShape.circle),
      ),
    );
  }
}

/// A popup trigger with the same icon box, focus outline and corner radius
/// as adjacent toolbar actions. The popup owns keyboard navigation.
class VigiaMenu<T> extends StatelessWidget {
  const VigiaMenu({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.label,
    this.selected = false,
    this.outlined = true,
    this.size = 40,
  });

  final Glyph icon;
  final String tooltip;
  final String? label;
  final PopupMenuItemBuilder<T> items;
  final PopupMenuItemSelected<T> onSelected;
  final bool selected;
  final bool outlined;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final ink = selected ? c.accentText : c.textMuted;
    return FocusOutline(
      radius: ow.shape.control,
      child: Material(
        type: MaterialType.transparency,
        child: PopupMenuButton<T>(
          tooltip: tooltip,
          position: PopupMenuPosition.under,
          onSelected: onSelected,
          itemBuilder: items,
          padding: EdgeInsets.zero,
          borderRadius: BorderRadius.circular(ow.shape.control),
          child: Ink(
            decoration: BoxDecoration(
              border: outlined
                  ? Border.all(color: selected ? c.accent : c.control)
                  : null,
              color: selected
                  ? c.accentSoft
                  : outlined
                  ? c.raised
                  : null,
              borderRadius: BorderRadius.circular(ow.shape.control),
            ),
            child: Container(
              width: label == null ? size : null,
              alignment: Alignment.center,
              constraints: BoxConstraints(minWidth: size, minHeight: size),
              padding: label == null
                  ? EdgeInsets.zero
                  : const EdgeInsets.symmetric(horizontal: OwSpace.s6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VigiaIcon(
                    icon,
                    color: ink,
                    semanticLabel: label == null ? tooltip : null,
                  ),
                  if (label != null) ...[
                    const SizedBox(width: OwSpace.s4),
                    Flexible(
                      child: Text(
                        label!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink,
                          fontWeight: OwWeight.medium,
                        ),
                      ),
                    ),
                    const SizedBox(width: OwSpace.s4),
                    VigiaIcon(
                      Glyph.chevronDown,
                      color: ink,
                      size: OwIcon.small,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class VigiaSegments extends StatelessWidget {
  const VigiaSegments({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return Container(
      decoration: BoxDecoration(
        color: ow.colors.sunken,
        borderRadius: BorderRadius.circular(ow.shape.row),
        border: Border.all(color: ow.colors.outline),
      ),
      padding: const EdgeInsets.all(OwSpace.s1),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

/// Exclusive choices share a line at normal sizes and stack when the labels
/// need the full width. The selected mark is both visible and announced.
class VigiaChoices<T> extends StatelessWidget {
  const VigiaChoices({
    super.key,
    required this.name,
    required this.choices,
    required this.value,
    required this.onChanged,
  });

  final String name;
  final List<(T, String)> choices;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return LayoutBuilder(
      builder: (context, box) {
        final space = box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
        final stack =
            space / choices.length < (choices.length == 2 ? 186 : 128);
        final width = stack
            ? box.maxWidth
            : (box.maxWidth - (choices.length - 1) * OwSpace.s3) /
                  choices.length;
        Widget pick(T option, String label) {
          final selected = value == option;
          final color = selected ? c.accentText : c.textMuted;
          return SizedBox(
            width: width,
            child: VigiaTile(
              key: ValueKey('$name.$option'),
              selected: selected,
              onTap: () => onChanged(option),
              color: selected ? c.accentSoft : c.surface,
              padding: const EdgeInsets.symmetric(
                horizontal: OwSpace.s4,
                vertical: OwSpace.s5,
              ),
              child: Row(
                mainAxisAlignment: stack
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    VigiaIcon(Glyph.check, size: OwIcon.normal, color: color),
                    const SizedBox(width: OwSpace.s3),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      textAlign: stack ? TextAlign.start : TextAlign.center,
                      style: TextStyle(
                        color: color,
                        fontSize: OwText.body,
                        fontWeight: selected
                            ? OwWeight.strong
                            : OwWeight.medium,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return Wrap(
          spacing: OwSpace.s3,
          runSpacing: OwSpace.s3,
          children: [
            for (final (option, label) in choices) pick(option, label),
          ],
        );
      },
    );
  }
}
