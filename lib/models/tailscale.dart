class TailscalePeer {
  final String hostname;
  final String os;
  final bool online;
  final bool direct;
  final String relay;

  const TailscalePeer({
    this.hostname = '',
    this.os = '',
    this.online = false,
    this.direct = false,
    this.relay = '',
  });

  factory TailscalePeer.fromJson(Map<String, Object?> json) {
    return TailscalePeer(
      hostname: json['hostname'] as String? ?? '',
      os: json['os'] as String? ?? '',
      online: json['online'] as bool? ?? false,
      direct: json['direct'] as bool? ?? false,
      relay: json['relay'] as String? ?? '',
    );
  }
}

class TailscaleStatus {
  final String backendState;
  final String authUrl;
  final String hostname;
  final String controlUrl;
  final String interfaceName;
  final String magicDnsSuffix;
  final List<String> addresses;
  final List<String> health;
  final bool online;
  final List<String> routes;
  final List<TailscalePeer> peers;

  const TailscaleStatus({
    this.backendState = '',
    this.authUrl = '',
    this.hostname = '',
    this.controlUrl = '',
    this.interfaceName = '',
    this.magicDnsSuffix = '',
    this.addresses = const [],
    this.health = const [],
    this.online = false,
    this.routes = const [],
    this.peers = const [],
  });

  bool get needsLogin => backendState == 'NeedsLogin';

  factory TailscaleStatus.fromJson(Map<String, Object?> json) {
    return TailscaleStatus(
      backendState: json['backend-state'] as String? ?? '',
      authUrl: json['auth-url'] as String? ?? '',
      hostname: json['hostname'] as String? ?? '',
      controlUrl: json['control-url'] as String? ?? '',
      interfaceName: json['interface-name'] as String? ?? '',
      magicDnsSuffix: json['magic-dns-suffix'] as String? ?? '',
      addresses: [
        for (final address in json['addresses'] as List? ?? const [])
          address.toString(),
      ],
      health: [
        for (final item in json['health'] as List? ?? const []) item.toString(),
      ],
      online: json['online'] as bool? ?? false,
      routes: [
        for (final route in json['routes'] as List? ?? const [])
          route.toString(),
      ],
      peers: [
        for (final peer in json['peers'] as List? ?? const [])
          if (peer is Map)
            TailscalePeer.fromJson(Map<String, Object?>.from(peer)),
      ],
    );
  }
}
