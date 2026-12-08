# Week 04 Resources - Networking

## Videos

### 1. Docker networking is CRAZY!! (you NEED to learn it)
- **Channel**: NetworkChuck
- **Link**: https://www.youtube.com/watch?v=bKFMS5C4CG0
- **Length**: 39 minutes
- **Level**: Beginner to intermediate
- **Why**: A hands-on tour of all seven network types, including the default bridge versus a
  user-defined bridge, with `ip address`, `bridge link` and `ping` on a real Linux host. It shows the
  veth pairs and the bridge that Docker Desktop hides inside its VM. Watch the bridge and user-defined
  sections closely; the macvlan and ipvlan parts are optional depth.
- **One thing to carry with you**: the video demonstrates connectivity mostly with `ping`. A successful
  ping proves a route exists, not that a service is listening on the right port and address. This week
  uses real HTTP calls for that reason.

### 2. Docker Networking Tutorial (Bridge - None - Host - IPvlan - Macvlan - Overlay)
- **Channel**: Anton Putra
- **Link**: https://www.youtube.com/watch?v=fBRgw5dyBd4
- **Level**: Intermediate
- **Why**: A denser, more precise tour of each driver. Use the chapters to watch only what you need:
  bridge at 2:12, host at 9:56, none at 12:02, ipvlan at 12:56, macvlan at 15:41, overlay at 17:30. The
  bridge and host chapters are the ones that matter for this week.

## Official documentation (read these properly)

| Topic | Link |
| --- | --- |
| Networking overview | https://docs.docker.com/engine/network/ |
| Bridge network driver (default versus user-defined) | https://docs.docker.com/engine/network/drivers/bridge/ |
| Port publishing and mapping | https://docs.docker.com/engine/network/port-publishing/ |
| Host network driver (including Docker Desktop support) | https://docs.docker.com/engine/network/drivers/host/ |
| `docker network create` reference (`--internal`, `--subnet`) | https://docs.docker.com/reference/cli/docker/network/create/ |
| Packet filtering and firewalls (`DOCKER-USER`, `ufw`) | https://docs.docker.com/engine/network/packet-filtering-firewalls/ |
| iptables details | https://docs.docker.com/engine/network/firewall-iptables/ |
| Docker Desktop networking | https://docs.docker.com/desktop/features/networking/ |
| Docker Desktop networking how-tos (`host.docker.internal`) | https://docs.docker.com/desktop/features/networking/networking-how-tos/ |
| Standalone bridge networking tutorial | https://docs.docker.com/engine/network/tutorials/standalone/ |

The two to read end to end are **Bridge network driver** (its "differences between user-defined bridges
and the default bridge" section is the official version of concepts section 5) and **Port publishing**.
If you will ever run Docker on a Linux server, also read **Packet filtering and firewalls**; it explains
why a published port can bypass `ufw`.

## Tools

### netshoot
- **Link**: https://github.com/nicolaka/netshoot
- **Why**: A container image with every network debugging tool you are likely to need (`dig`, `curl`,
  `ss`, `ip`, `tcpdump`, `iperf3`, `nmap` and more). Its real value is the
  `--network container:<name>` pattern, which drops the tools into a running container's network
  namespace without changing its image. This course pins `nicolaka/netshoot:v0.14`.

### Your own client's timeout settings
Look up, for the HTTP client and database driver your team actually uses, the default connect timeout
and total timeout. Many default to none or to minutes. Exercise 4 shows what that costs.

## Suggested media diet for this week

1. NetworkChuck, bridge and user-defined sections (about 20 minutes).
2. The **Bridge network driver** docs page, in full (20 minutes).
3. The **Port publishing** docs page (15 minutes).
4. Anton Putra's host and none chapters (5 minutes).
5. The **Docker Desktop networking how-tos** if you use Docker Desktop (10 minutes).

Everything else is optional depth.
