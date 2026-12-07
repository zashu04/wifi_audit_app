import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SSID normalization and mismatch tests', () {
    String normalizeSsid(String? ssid) {
      if (ssid == null) return '';
      var s = ssid.trim();
      if (s.startsWith('"') && s.endsWith('"') && s.length >= 2) {
        s = s.substring(1, s.length - 1);
      }
      return s.trim().toLowerCase();
    }

    bool isSsidMismatch({
      required bool? wifiConnected,
      required String? wifiSsid,
      required String activeSsid,
    }) {
      if (wifiConnected != true) return false;
      if (wifiSsid == null || wifiSsid.isEmpty || wifiSsid == '<unknown ssid>') {
        return false;
      }
      final live = normalizeSsid(wifiSsid);
      final target = normalizeSsid(activeSsid);
      return live.isNotEmpty && target.isNotEmpty && live != target;
    }

    test('Identifies exact matching SSID', () {
      expect(
        isSsidMismatch(
          wifiConnected: true,
          wifiSsid: 'Protasco Wifi',
          activeSsid: 'Protasco Wifi',
        ),
        isFalse,
      );
    });

    test('Identifies matching SSID with quotes and casing variations', () {
      expect(
        isSsidMismatch(
          wifiConnected: true,
          wifiSsid: '"Protasco Wifi"',
          activeSsid: 'protasco wifi',
        ),
        isFalse,
      );
      expect(
        isSsidMismatch(
          wifiConnected: true,
          wifiSsid: ' Decentrum Wifi ',
          activeSsid: 'Decentrum Wifi',
        ),
        isFalse,
      );
    });

    test('Detects mismatch when connected to different SSID', () {
      expect(
        isSsidMismatch(
          wifiConnected: true,
          wifiSsid: 'Home_Wifi_Guest',
          activeSsid: 'IKRAM Works Wifi',
        ),
        isTrue,
      );

      expect(
        isSsidMismatch(
          wifiConnected: true,
          wifiSsid: 'Decentrum Wifi',
          activeSsid: 'Protasco Wifi',
        ),
        isTrue,
      );

      expect(
        isSsidMismatch(
          wifiConnected: true,
          wifiSsid: 'ISRA',
          activeSsid: 'i2energy Warehouse',
        ),
        isTrue,
      );
    });

    test('Does not flag mismatch when Wi-Fi is disconnected or unknown', () {
      expect(
        isSsidMismatch(
          wifiConnected: false,
          wifiSsid: 'Protasco Wifi',
          activeSsid: 'Protasco Wifi',
        ),
        isFalse,
      );

      expect(
        isSsidMismatch(
          wifiConnected: true,
          wifiSsid: '<unknown ssid>',
          activeSsid: 'Protasco Wifi',
        ),
        isFalse,
      );

      expect(
        isSsidMismatch(
          wifiConnected: true,
          wifiSsid: null,
          activeSsid: 'Protasco Wifi',
        ),
        isFalse,
      );
    });
  });
}
