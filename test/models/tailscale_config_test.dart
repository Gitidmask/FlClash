import 'dart:convert';

import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('config stores tailscale settings independently of profiles', () {
    final json =
        jsonDecode(jsonEncode(Config.realFromJson(null).toJson()))
            as Map<String, dynamic>;
    final tailscale = json['tailscaleProps'];

    expect(tailscale, isA<Map>());
    expect((tailscale as Map)['enabled'], false);
    expect((tailscale)['routeTailnet'], true);
    expect((tailscale)['udp'], true);
  });

  test('tailscale settings redact the auth key from diagnostics', () {
    const authKey = 'tskey-auth-sensitive-value';
    const props = TailscaleProps(authKey: authKey);

    expect(props.toString(), isNot(contains(authKey)));
    expect(props.toString(), contains('authKey: ***'));
  });

  test('tailscale subnet routes survive json', () {
    const props = TailscaleProps(routes: ['10.64.173.0/24', 'fd00::/8']);

    final decoded = TailscaleProps.fromJson(
      jsonDecode(jsonEncode(props.toJson())) as Map<String, Object?>,
    );

    expect(decoded.routes, ['10.64.173.0/24', 'fd00::/8']);
  });

  test('tailscale status parses subnet routes', () {
    final status = TailscaleStatus.fromJson({
      'online': true,
      'routes': ['10.64.173.0/24'],
    });

    expect(status.routes, ['10.64.173.0/24']);
  });

  test('tailscale status parses peers', () {
    final status = TailscaleStatus.fromJson({
      'online': true,
      'peers': [
        {
          'hostname': 'idmask-pc',
          'os': 'linux',
          'online': true,
          'direct': true,
          'relay': '',
        },
        {
          'hostname': 'idmask-server',
          'os': 'windows',
          'online': true,
          'direct': false,
          'relay': 'hkg',
        },
        {
          'hostname': 'matepad-air',
          'os': 'HarmonyOS',
          'online': false,
          'direct': false,
          'relay': '',
        },
      ],
    });

    expect(status.peers, hasLength(3));
    expect(status.peers.first.hostname, 'idmask-pc');
    expect(status.peers.first.online, isTrue);
    expect(status.peers.first.direct, isTrue);
    expect(status.peers[1].relay, 'hkg');
    expect(status.peers.last.hostname, 'matepad-air');
    expect(status.peers.last.online, isFalse);
  });
}
