import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/crash_report.dart';
import '../../core/device.dart';

/// An error report to send: a QR that opens it, filled in, as a GitHub issue
/// on a phone (a TV has no browser to speak of), plus "open" and "copy" where
/// there is a browser and a clipboard.
class ReportScreen extends StatefulWidget {
  final Report report;

  /// "Continuar" (after a crash, the app starts when the report is closed).
  final String closeLabel;

  /// Instead of going back (the report shown before the app starts).
  final VoidCallback? onClose;

  const ReportScreen({super.key, required this.report, this.closeLabel = 'Cerrar', this.onClose});

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  bool _full = false;

  Report get r => widget.report;

  void _close() => widget.onClose != null ? widget.onClose!() : Navigator.maybePop(context);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = Device.compact(context);
    // A phone or tablet opens the page itself; a TV needs a phone for it.
    final showQr = !Device.touch;
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          r.reason != null ? 'TripleTV se cerró la última vez' : 'Informar de un problema',
          style: compact ? theme.textTheme.headlineSmall : theme.textTheme.headlineMedium,
        ),
        const SizedBox(height: 12),
        Text(
          [
            if (r.reason != null) 'Si nos mandas el informe podremos ver qué falló.',
            showQr
                ? 'Escanea el código con el móvil: se abre en GitHub ya rellenado (hace falta una cuenta).'
                : 'Ábrelo en el navegador: sale en GitHub ya rellenado (hace falta una cuenta).',
            r.reason != null ? 'Cuenta qué estabas haciendo y envíalo.' : 'Cuenta qué pasó y envíalo.',
          ].join(' '),
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 8),
        Text(
          'Solo lleva datos técnicos: el aparato, la versión y el error. Nunca tu usuario, contraseña ni las direcciones de tus listas.',
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        if (r.reason != null) _row(context, 'Qué pasó', r.reason!),
        _row(context, 'Aparato', r.device),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FilledButton.icon(
              autofocus: true,
              onPressed: _close,
              icon: const Icon(Icons.check),
              label: Text(widget.closeLabel),
            ),
            if (!Device.isTv)
              OutlinedButton.icon(
                onPressed: () => launchUrl(Uri.parse(r.browserUrl), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Abrir en el navegador'),
              ),
            if (!Device.isTv)
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: r.body));
                  ScaffoldMessenger.maybeOf(context)
                      ?.showSnackBar(const SnackBar(content: Text('Informe copiado: pégalo en la issue')));
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copiar informe'),
              ),
            OutlinedButton.icon(
              onPressed: () => setState(() => _full = !_full),
              icon: Icon(_full ? Icons.expand_less : Icons.description_outlined),
              label: Text(_full ? 'Ocultar informe' : 'Ver informe'),
            ),
          ],
        ),
      ],
    );
    final qr = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
      child: SizedBox.square(
        dimension: compact ? 240 : 420,
        child: QrView(data: r.qrUrl),
      ),
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(compact ? 20 : 48),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!showQr)
                info
              else if (compact) ...[
                info,
                const SizedBox(height: 24),
                Center(child: qr),
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: info),
                    const SizedBox(width: 48),
                    qr,
                  ],
                ),
              if (_full) ...[
                const SizedBox(height: 24),
                Focus(
                  // Reachable with the remote, so the text can be scrolled.
                  child: Builder(
                    builder: (context) => Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Focus.of(context).hasFocus ? scheme.primary : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: SelectableText(
                        r.body,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.35),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            TextSpan(text: value),
          ],
        ),
        style: theme.textTheme.bodyLarge,
      ),
    );
  }
}

/// A QR code, black on the white around it.
class QrView extends StatelessWidget {
  final String data;

  const QrView({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final image = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.low));
    return CustomPaint(painter: _QrPainter(image));
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;

  _QrPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    final n = image.moduleCount;
    final cell = size.shortestSide / n;
    final paint = Paint()..color = Colors.black;
    final path = Path();
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        // A hair bigger than the cell so no seams show between modules.
        if (image.isDark(y, x)) path.addRect(Rect.fromLTWH(x * cell, y * cell, cell + 0.5, cell + 0.5));
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
