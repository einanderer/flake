{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.anderer.network.ttvpn;
  iface = cfg.interfaceName;

  fullTunnel = cfg.client != null && cfg.client.fullTunnel;
  # Routing table of the full tunnel; also the mark on the tunnel's own
  # packets, which keeps them out of that table.
  fullTunnelTable = 51820;
  networkctl = lib.getExe' config.systemd.package "networkctl";
  # ttvpn-full.service puts this drop-in in place, so networkd owns the rules
  # and restores them when it restarts.
  fullTunnelDropInPath = "/run/systemd/network/40-${iface}.network.d/full-tunnel.conf";
  fullTunnelDropIn = pkgs.writeText "${iface}-full-tunnel.conf" ''
    [Network]
    ${lib.concatMapStringsSep "\n" (
      server: "DNS=${server}"
    ) config.services.resolved.settings.Resolve.FallbackDNS}
    Domains=~.

    [Route]
    Destination=0.0.0.0/0
    Table=${toString fullTunnelTable}

    [Route]
    Destination=::/0
    Table=${toString fullTunnelTable}

    # Routes in main that are more specific than a default route still win.
    [RoutingPolicyRule]
    Family=both
    Priority=1000
    Table=main
    SuppressPrefixLength=0

    [RoutingPolicyRule]
    Family=both
    Priority=1001
    FirewallMark=${toString fullTunnelTable}
    InvertRule=true
    Table=${toString fullTunnelTable}
  '';
in
{
  options.anderer.network.ttvpn = {
    enable = lib.mkEnableOption "ttvpn WireGuard mesh";

    interfaceName = lib.mkOption {
      type = lib.types.str;
      default = "ttvpn";
      description = "WireGuard interface name.";
    };

    mtu = lib.mkOption {
      type = lib.types.int;
      default = 1300;
      description = "WireGuard interface MTU.";
    };

    privateKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "WireGuard private key (SOPS path).";
    };

    hub = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            listenPort = lib.mkOption {
              type = lib.types.port;
              description = "UDP listen port on the VPN hub.";
            };
            addresses = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = "Interface addresses, e.g. 10.111.101.1/24.";
            };
            peers = lib.mkOption {
              type = lib.types.listOf (
                lib.types.submodule {
                  options = {
                    name = lib.mkOption {
                      type = lib.types.str;
                      description = "Peer label (documentation only).";
                    };
                    publicKey = lib.mkOption {
                      type = lib.types.str;
                      description = "WireGuard public key of the peer.";
                    };
                    allowedIPs = lib.mkOption {
                      type = lib.types.listOf lib.types.str;
                      description = "Allowed IPs for this peer.";
                    };
                    presharedKeyFile = lib.mkOption {
                      type = lib.types.nullOr lib.types.path;
                      default = null;
                      description = "Optional preshared key file path.";
                    };
                  };
                }
              );
              description = "WireGuard peers on the hub.";
            };
          };
        }
      );
      default = null;
      description = "Hub configuration (tentacle). Mutually exclusive with client.";
    };

    client = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            addresses = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = "Addresses on the local WireGuard interface.";
            };
            endpoint = lib.mkOption {
              type = lib.types.str;
              description = "Hub endpoint host:port.";
            };
            peerPublicKey = lib.mkOption {
              type = lib.types.str;
              description = "Hub public key.";
            };
            allowedIPs = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = "Split-tunnel prefixes routed via the VPN.";
            };
            presharedKeyFile = lib.mkOption {
              type = lib.types.nullOr lib.types.path;
              default = null;
              description = "Optional preshared key file path.";
            };
            persistentKeepalive = lib.mkOption {
              type = lib.types.int;
              default = 25;
              description = "NAT traversal keepalive interval in seconds.";
            };
            fullTunnel = lib.mkEnableOption ''
              a switchable full tunnel: `ttvpn-full on` routes all traffic
              and DNS through the hub, `ttvpn-full off` returns to the split
              tunnel. Off after boot'';
          };
        }
      );
      default = null;
      description = "Client configuration (laptops). Mutually exclusive with hub.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = (cfg.hub != null) != (cfg.client != null);
        message = "anderer.network.ttvpn: set exactly one of hub or client.";
      }
      {
        assertion = cfg.privateKeyFile != null;
        message = "anderer.network.ttvpn.privateKeyFile must be set.";
      }
    ];

    systemd.network = {
      netdevs."40-${iface}" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = iface;
          MTUBytes = cfg.mtu;
        };
        wireguardConfig = lib.mkMerge [
          {
            PrivateKeyFile = cfg.privateKeyFile;
          }
          (lib.mkIf (cfg.hub != null) {
            ListenPort = cfg.hub.listenPort;
          })
          (lib.mkIf fullTunnel {
            FirewallMark = fullTunnelTable;
          })
        ];
        wireguardPeers =
          if cfg.hub != null then
            map (
              peer:
              lib.filterAttrs (_: v: v != null) {
                PublicKey = peer.publicKey;
                AllowedIPs = peer.allowedIPs;
                PresharedKeyFile = peer.presharedKeyFile;
              }
            ) cfg.hub.peers
          else
            [
              (lib.filterAttrs (_: v: v != null) {
                PublicKey = cfg.client.peerPublicKey;
                Endpoint = cfg.client.endpoint;
                AllowedIPs =
                  cfg.client.allowedIPs
                  ++ lib.optionals fullTunnel [
                    "0.0.0.0/0"
                    "::/0"
                  ];
                PersistentKeepalive = cfg.client.persistentKeepalive;
                PresharedKeyFile = cfg.client.presharedKeyFile;
              })
            ];
      };

      networks."40-${iface}" = {
        matchConfig.Name = iface;
        address = if cfg.hub != null then cfg.hub.addresses else cfg.client.addresses;
        networkConfig = lib.mkIf (cfg.hub != null) {
          IPv4Forwarding = true;
          IPv6Forwarding = true;
        };
        routes =
          if cfg.hub != null then
            [
              { Destination = "10.0.0.0/24"; } # muss noch schoen gemacht werden
              { Destination = "10.111.101.0/24"; }
            ]
          else
            map (Destination: { inherit Destination; }) cfg.client.allowedIPs;
      };

    };

    systemd.services.ttvpn-full = lib.mkIf fullTunnel {
      description = "Route all traffic through ${iface}";
      after = [ "systemd-networkd.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = [
          "${lib.getExe' pkgs.coreutils "install"} -Dm444 ${fullTunnelDropIn} ${fullTunnelDropInPath}"
          "${networkctl} reload"
        ];
        # Also runs after a failed start.
        ExecStopPost = [
          "${lib.getExe' pkgs.coreutils "rm"} -f ${fullTunnelDropInPath}"
          "${networkctl} reload"
        ];
      };
    };

    security.polkit.extraConfig = lib.mkIf fullTunnel ''
      // ttvpn-full on|off without a password.
      polkit.addRule(function (action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units"
            && action.lookup("unit") == "ttvpn-full.service"
            && subject.user == "anderer") {
          return polkit.Result.YES;
        }
      });
    '';

    environment.systemPackages = lib.mkIf fullTunnel [
      (pkgs.writeShellApplication {
        name = "ttvpn-full";
        text = ''
          case "''${1-}" in
            on) systemctl start ttvpn-full.service ;;
            off) systemctl stop ttvpn-full.service ;;
            status)
              if systemctl is-active --quiet ttvpn-full.service; then
                echo on
              else
                echo off
              fi
              ;;
            *)
              echo "usage: ttvpn-full on|off|status" >&2
              exit 2
              ;;
          esac
        '';
      })
    ];
  };
}
