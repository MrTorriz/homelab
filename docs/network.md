# Network

The home network was rebuilt in December 2026: the ISP's router and an unmanaged switch gave way to a UniFi gateway and a managed switch. The point was not speed. It was being able to see and enforce what the network allows.

Addresses, network names and firmware versions are left out on purpose.

## Layout

| Segment | Who | Can reach |
|---|---|---|
| Main | Server, computers, phones, TV | Each other and the internet |
| Guest | Visitors, on their own VLAN and Wi-Fi | The internet only |

- **Guest Wi-Fi is off unless someone is visiting.** Clients are isolated from each other, from the main network and from the gateway's own management ports.
- **The server is wired** and has a static address plus a matching reservation. The network card is named by MAC address, so a firewall rule never points at a name that no longer exists.
- **The addressing plan is fixed.** Infrastructure, computers, media devices and phones have their own ranges, and the DHCP pool starts above them. An address says what kind of device it belongs to.

## What is closed

| Control | State | Why |
|---|---|---|
| Port forwards | 0 | External access is an outbound tunnel |
| UPnP | off | A device should not be able to open a port by itself |
| IPv6 | off, WAN and LAN | One protocol to firewall, and no path around the VPN |
| Inbound VPN servers | none | The tunnel covers remote access |
| SSH on the gateway | off | Managed through its own UI and API |
| Intrusion prevention | blocking, on both networks | Known-bad traffic is dropped, not only reported |

Behind the gateway, UFW on the host denies incoming traffic by default, and published container ports have their own rule in the `DOCKER-USER` chain. See [security](security.md#layers).

## DNS

DNS is where most home networks leak without noticing, so it is enforced and not just configured:

1. DHCP hands out one resolver: AdGuard Home on the server. There is no secondary. A client treats a "backup" resolver as an equal and uses it whenever it likes, which means unfiltered lookups at random.
2. The gateway blocks outbound DNS and DNS-over-TLS (ports 53 and 853) for every device except the server.
3. The gateway refuses DNS queries to itself from the main network, so it cannot be used as a way around the filter.
4. The server resolves through the VPN and does not depend on its own AdGuard container.

The price of point 1 is that the LAN loses DNS when AdGuard is down. [The runbook](runbook.md#4-dns-stops-resolving-on-the-lan) covers that, and it is a better failure than one nobody sees.

**What this does not stop:** DNS over HTTPS. An app that brings its own resolver on port 443 looks like any other web traffic. It has to be turned off in the app.

## Checking it

Configuration says what should happen. These commands show what does happen. Run them from an ordinary client, never from the server:

```bash
dig @"$DNS_SERVER" example.com +short        # AdGuard answers
dig @1.1.1.1 example.com +time=3 +tries=1    # must time out
dig @"$GATEWAY_IP" example.com +time=3 +tries=1   # must time out
nc -vz -w 3 1.1.1.1 853                      # must fail
```

From the guest network, also confirm that the server and the gateway's admin page are unreachable. A test from an allowlisted admin computer gives a false pass; [that has happened here](lessons-learned.md#a-firewall-rule-that-matched-nothing-for-ten-weeks).

## Known gaps

- The VPN covers the server, not the network. Other devices need their own client.
- The gateway's own logs are not collected in Loki.
- There is no separate network for smart-home devices, because there are none left.
