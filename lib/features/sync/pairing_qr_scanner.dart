import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Camera-based scanner for owner-issued POS PRO pairing invitations.
class PairingQrScannerDialog extends StatefulWidget {
  const PairingQrScannerDialog({super.key});

  @override
  State<PairingQrScannerDialog> createState() => _PairingQrScannerDialogState();
}

class _PairingQrScannerDialogState extends State<PairingQrScannerDialog> {
  bool _handled = false;

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue?.trim();
      if (value == null || value.isEmpty) continue;
      _handled = true;
      Navigator.of(context).pop(value);
      return;
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Scan POS PRO pairing QR'),
    content: SizedBox(
      width: 340,
      height: 340,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: MobileScanner(
          onDetect: _onDetect,
          errorBuilder: (context, error) => Center(
            child: Text('Camera unavailable: ${error.errorCode.name}'),
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ],
  );
}
