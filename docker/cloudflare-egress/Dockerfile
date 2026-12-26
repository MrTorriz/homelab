# WARP client for the cloudflared egress namespace (tunnel_only mode).
# Base image pinned by digest; the WARP .deb pinned by version and SHA256 and
# only unpacked with dpkg-deb -x (no maintainer scripts, no systemd units).
# Debian dependencies come from the archive at build time and are not pinned
# individually.
FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl iproute2 nftables python3 procps libdbus-1-3 libcap2 libpcap0.8 libtss2-esys-3.0.2-0 libtss2-tctildr0 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL --max-time 120 https://pkg.cloudflareclient.com/pool/bookworm/main/c/cloudflare-warp/cloudflare-warp_2026.9.3927.0_amd64.deb -o /tmp/warp.deb \
 && echo '2f21db8b715e1aea0e927f42c55128ec38b587e3dd2a415c942f26d57dc20e8a  /tmp/warp.deb' | sha256sum -c - \
 && dpkg-deb -x /tmp/warp.deb /opt/warp \
 && ln -s /opt/warp/bin/warp-svc /usr/local/bin/warp-svc \
 && ln -s /opt/warp/bin/warp-cli /usr/local/bin/warp-cli \
 && rm /tmp/warp.deb
RUN apt-get update && apt-get install -y --no-install-recommends libnss3 && rm -rf /var/lib/apt/lists/*
COPY entrypoint.sh healthcheck.sh /usr/local/sbin/
RUN chmod 0755 /usr/local/sbin/entrypoint.sh /usr/local/sbin/healthcheck.sh
ENV RUST_LOG=warn
ENTRYPOINT ["/usr/local/sbin/entrypoint.sh"]
