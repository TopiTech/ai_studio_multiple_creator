import 'package:material_ui/material_ui.dart';

import '../models/generation_models.dart';

/// Review and utility actions for a generated image.
///
/// Renders icon buttons when there is enough horizontal room, and folds
/// them into one compact overflow menu inside narrow panes or tiles.
class ReviewActionButtons extends StatelessWidget {
  const ReviewActionButtons({
    super.key,
    required this.record,
    required this.onTogglePicked,
    required this.onToggleRejected,
    required this.onToggleFavorite,
    this.onEditNote,
    this.onAddToReference,
    this.onCopyOrShare,
    this.onDownload,
    this.downloadEnabled = true,
    this.isDownloading = false,
    this.reviewEnabled = true,
    this.isUpdatingReview = false,
    this.usesShareSheet = false,
    this.onRegenerate,
    this.regenerateEnabled = true,
    this.regenerateTooltip = '再生成',
    this.compact = false,
    this.foldUtilityActions = false,
  });

  final GeneratedImageRecord record;
  final VoidCallback onTogglePicked;
  final VoidCallback onToggleRejected;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onEditNote;
  final VoidCallback? onAddToReference;
  final VoidCallback? onCopyOrShare;
  final VoidCallback? onDownload;
  final bool downloadEnabled;
  final bool isDownloading;
  final bool reviewEnabled;
  final bool isUpdatingReview;
  final bool usesShareSheet;
  final VoidCallback? onRegenerate;
  final bool regenerateEnabled;
  final String regenerateTooltip;
  final bool compact;
  final bool foldUtilityActions;

  bool get _isPicked => record.status == ReviewStatus.picked;
  bool get _isRejected => record.status == ReviewStatus.rejected;
  bool get _canDownload => onDownload != null && downloadEnabled && !isDownloading;

  String get _copyOrShareLabel =>
      usesShareSheet ? '画像を共有' : 'クリップボードにコピー';
  IconData get _copyOrShareIcon =>
      usesShareSheet ? Icons.share_outlined : Icons.content_copy_outlined;

  void _handleMenuSelection(String value) {
    if (value == 'picked' && reviewEnabled && !isUpdatingReview) {
      onTogglePicked();
    } else if (value == 'rejected' && reviewEnabled && !isUpdatingReview) {
      onToggleRejected();
    } else if (value == 'favorite' && reviewEnabled && !isUpdatingReview) {
      onToggleFavorite();
    } else if (value == 'note') {
      onEditNote?.call();
    } else if (value == 'add_reference') {
      onAddToReference?.call();
    } else if (value == 'copy_or_share') {
      onCopyOrShare?.call();
    } else if (value == 'download' && _canDownload) {
      onDownload?.call();
    } else if (value == 'regenerate' && regenerateEnabled) {
      onRegenerate?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final pickedColor = isDark ? Colors.green.shade400 : Colors.green.shade800;
    final favoriteColor = isDark
        ? Colors.amber.shade300
        : const Color(0xFF9A5B00);
    final allowReview = reviewEnabled && !isUpdatingReview;
    if (compact) {
      return PopupMenuButton<String>(
        tooltip: record.note.isNotEmpty ? '画像の操作（メモあり）' : '画像の操作',
        padding: EdgeInsets.zero,
        onSelected: _handleMenuSelection,
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'picked',
            enabled: allowReview,
            child: Row(
              children: [
                Icon(
                  _isPicked ? Icons.check_circle : Icons.check_circle_outline,
                  size: 18,
                  color: _isPicked ? pickedColor : null,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _isPicked ? '採用解除' : '採用',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'rejected',
            enabled: allowReview,
            child: Row(
              children: [
                Icon(
                  _isRejected ? Icons.cancel : Icons.cancel_outlined,
                  size: 18,
                  color: _isRejected ? theme.colorScheme.error : null,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _isRejected ? '却下解除' : '却下',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'favorite',
            enabled: allowReview,
            child: Row(
              children: [
                Icon(
                  record.isFavorite ? Icons.star : Icons.star_border,
                  size: 18,
                  color: record.isFavorite ? favoriteColor : null,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    record.isFavorite ? 'お気に入り解除' : 'お気に入り',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (onEditNote != null)
            PopupMenuItem(
              value: 'note',
              child: Row(
                children: [
                  Icon(
                    record.note.isNotEmpty
                        ? Icons.sticky_note_2
                        : Icons.edit_note,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      record.note.isNotEmpty ? 'メモを編集（入力済）' : 'メモを編集',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (onAddToReference != null)
            const PopupMenuItem(
              value: 'add_reference',
              child: Row(
                children: [
                  Icon(Icons.add_photo_alternate_outlined, size: 18),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '参照画像に追加',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (onCopyOrShare != null)
            PopupMenuItem(
              value: 'copy_or_share',
              child: Row(
                children: [
                  Icon(_copyOrShareIcon, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _copyOrShareLabel,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (onDownload != null)
            PopupMenuItem(
              value: 'download',
              enabled: _canDownload,
              child: Row(
                children: [
                  if (isDownloading)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    const Icon(Icons.download_outlined, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      isDownloading ? 'ダウンロード中...' : '画像をダウンロード',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (onRegenerate != null)
            PopupMenuItem(
              value: 'regenerate',
              enabled: regenerateEnabled,
              child: Row(
                children: [
                  const Icon(Icons.refresh, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      regenerateTooltip,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: SizedBox(
          width: 32,
          height: 32,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (isUpdatingReview || isDownloading)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const Icon(Icons.more_horiz, size: 18),
              if (record.note.isNotEmpty)
                Positioned(
                  right: 5,
                  top: 6,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(
          tooltip: _isPicked ? '採用解除' : '採用',
          icon: _isPicked ? Icons.check_circle : Icons.check_circle_outline,
          color: _isPicked ? pickedColor : null,
          onPressed: allowReview ? onTogglePicked : null,
        ),
        _IconAction(
          tooltip: _isRejected ? '却下解除' : '却下',
          icon: _isRejected ? Icons.cancel : Icons.cancel_outlined,
          color: _isRejected ? theme.colorScheme.error : null,
          onPressed: allowReview ? onToggleRejected : null,
        ),
        _IconAction(
          tooltip: record.isFavorite ? 'お気に入り解除' : 'お気に入り',
          icon: record.isFavorite ? Icons.star : Icons.star_border,
          color: record.isFavorite ? favoriteColor : null,
          onPressed: allowReview ? onToggleFavorite : null,
        ),
        if (onEditNote != null)
          _IconAction(
            tooltip: record.note.isNotEmpty ? 'メモ（入力済）' : 'メモ',
            icon: record.note.isNotEmpty
                ? Icons.sticky_note_2
                : Icons.sticky_note_2_outlined,
            onPressed: onEditNote!,
          ),
        if (!foldUtilityActions && onAddToReference != null)
          _IconAction(
            tooltip: '参照画像に追加',
            icon: Icons.add_photo_alternate_outlined,
            onPressed: onAddToReference!,
          ),
        if (!foldUtilityActions && onCopyOrShare != null)
          _IconAction(
            tooltip: _copyOrShareLabel,
            icon: _copyOrShareIcon,
            onPressed: onCopyOrShare!,
          ),
        if (!foldUtilityActions && onDownload != null)
          _IconAction(
            tooltip: isDownloading ? 'ダウンロード中...' : '画像をダウンロード',
            icon: Icons.download_outlined,
            isBusy: isDownloading,
            onPressed: _canDownload ? onDownload : null,
          ),
        if (onRegenerate != null)
          _IconAction(
            tooltip: regenerateTooltip,
            icon: Icons.refresh,
            onPressed: regenerateEnabled ? onRegenerate : null,
          ),
        if (foldUtilityActions &&
            (onAddToReference != null ||
                onCopyOrShare != null ||
                onDownload != null))
          PopupMenuButton<String>(
            tooltip: 'その他の操作',
            padding: EdgeInsets.zero,
            onSelected: _handleMenuSelection,
            itemBuilder: (_) => [
              if (onAddToReference != null)
                const PopupMenuItem(
                  value: 'add_reference',
                  child: Row(
                    children: [
                      Icon(Icons.add_photo_alternate_outlined, size: 18),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '参照画像に追加',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              if (onCopyOrShare != null)
                PopupMenuItem(
                  value: 'copy_or_share',
                  child: Row(
                    children: [
                      Icon(_copyOrShareIcon, size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _copyOrShareLabel,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              if (onDownload != null)
                PopupMenuItem(
                  value: 'download',
                  enabled: _canDownload,
                  child: Row(
                    children: [
                      if (isDownloading)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        const Icon(Icons.download_outlined, size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          isDownloading ? 'ダウンロード中...' : '画像をダウンロード',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            child: const SizedBox(
              width: 28,
              height: 32,
              child: Icon(Icons.more_vert, size: 18),
            ),
          ),
      ],
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.color,
    this.isBusy = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color? color;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      iconSize: 18,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      color: color,
      icon: isBusy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon),
      onPressed: onPressed,
    );
  }
}
