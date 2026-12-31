import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/update_check.dart';
import '../models/strings.dart';

/// Shows one update-check result (v0.7.0), EN/MM.
///
/// Honest by design: the release URL is selectable text with a Copy
/// button (no url_launcher dependency, nothing opens by itself) and
/// the dialog says plainly that nothing is downloaded or installed
/// automatically.
Future<void> showUpdateCheckDialog(
  BuildContext context,
  AppStrings s,
  UpdateCheckResult result,
) {
  final (icon, title, body) = switch (result.status) {
    UpdateStatus.updateAvailable => (
      Icons.system_update_alt_outlined,
      s.updateAvailableTitle(result.latestVersion ?? ''),
      s.updateAvailableBody(result.currentVersion, result.latestVersion ?? ''),
    ),
    UpdateStatus.upToDate => (
      Icons.check_circle_outline,
      s.upToDateTitle,
      s.upToDateBody(result.currentVersion, result.latestVersion ?? ''),
    ),
    UpdateStatus.error => (
      Icons.cloud_off_outlined,
      s.updateCheckFailed,
      result.message ??
          s.pick(
            'The update check could not run. Nothing was downloaded.',
            'Update စစ်လို့ မရပါ။ ဘာမှ download မလုပ်ပါ။',
          ),
    ),
  };
  final url = result.releaseUrl;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(icon),
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(body),
            if (result.releaseName != null &&
                result.status == UpdateStatus.updateAvailable) ...[
              const SizedBox(height: 8),
              Text(
                result.releaseName!,
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ],
            if (url != null && result.status != UpdateStatus.error) ...[
              const SizedBox(height: 12),
              SelectableText(
                url,
                style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(dialogContext).colorScheme.primary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (url != null && result.status != UpdateStatus.error)
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (dialogContext.mounted) {
                ScaffoldMessenger.of(
                  dialogContext,
                ).showSnackBar(SnackBar(content: Text(s.releaseLinkCopied)));
              }
            },
            icon: const Icon(Icons.copy_outlined),
            label: Text(s.copyReleaseLink),
          ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(s.pick('OK', 'ကောင်းပါပြီ')),
        ),
      ],
    ),
  );
}
