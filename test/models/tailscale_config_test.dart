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

  test('tailscale peer exposes activity, relay and addresses', () {
    final peer = TailscalePeer.fromJson({
      'hostname': 'idmask-server',
      'os': 'windows',
      'online': true,
      'active': true,
      'direct': false,
      'peer-relay': '',
      'relay': 'lax',
      'relay-name': 'Los Angeles',
      'addresses': ['100.64.0.2', 'fd7a:115c:a1e0::2'],
    });

    expect(peer.active, isTrue);
    expect(peer.direct, isFalse);
    expect(peer.peerRelay, isEmpty);
    expect(peer.relay, 'lax');
    expect(peer.relayName, 'Los Angeles');
    expect(peer.addresses, ['100.64.0.2', 'fd7a:115c:a1e0::2']);
  });

  test('tailscale ping result parses latency and route mode', () {
    final result = TailscalePingResult.fromJson({
      'latency-ms': 1166,
      'direct': false,
      'peer-relay': '',
      'relay': 'lax',
      'relay-name': 'Los Angeles',
    });

    expect(result.latencyMs, 1166);
    expect(result.direct, isFalse);
    expect(result.peerRelay, isEmpty);
    expect(result.relay, 'lax');
    expect(result.relayName, 'Los Angeles');
  });
}
