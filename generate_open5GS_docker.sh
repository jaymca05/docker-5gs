#!/usr/bin/env bash
set -e

ROOT="open5gs-docker"
ZIPNAME="open5gs-docker-sa-v2.7.6.zip"

echo "Cleaning up old directories / zips ..."
rm -rf "${ROOT}" "${ZIPNAME}"

echo "Creating directory tree under '${ROOT}' ..."
mkdir -p ${ROOT}/{base,nrf,amf,smf,upf,udm,udr,ausf,pcf}
touch ${ROOT}/README.md
touch ${ROOT}/docker-compose.yml

# --- base/Dockerfile ---
cat > ${ROOT}/base/Dockerfile << 'EOF'

FROM ubuntu:22.04 AS base

# Install build dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential \
      cmake \
      git \
      wget \
      libsctp-dev \
      libssl-dev \
      libnghttp2-dev \
      libmongoc-dev \
      libbson-dev \
      pkg-config \
      ca-certificates \
      curl \
      python3-pip \
      python3-setuptools \
      python3-wheel \
      ninja-build \
      flex \
      bison \
      libgnutls28-dev \
      libgcrypt-dev \
      libyaml-dev \
      libmicrohttpd-dev \
      libcurl4-gnutls-dev \
      libtins-dev \
      libtalloc-dev \
      meson \
      libidn-dev \
      libnghttp2-dev \
      libsctp-dev \
      libtalloc2 \
      libmicrohttpd12 \
      libcurl4-gnutls-dev \
      libyaml-0-2 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt

# Clone Open5GS at tag v2.7.6
RUN git clone --branch v2.7.6 https://github.com/open5gs/open5gs.git

WORKDIR /opt/open5gs
RUN meson build --prefix=`pwd`/install && \
    ninja -C build && \
    ninja -C build install
RUN echo "/opt/open5gs/install/lib" > /etc/ld.so.conf.d/open5gs.conf && ldconfig
# Keep the source + built artifacts
# Expose necessary ports (adjust as needed)

WORKDIR /open5gs
# Create runtime directories
RUN mkdir -p /open5gs 

# Runtime stage
#FROM ubuntu:22.04


EXPOSE 3000 5000 5001 5002

# Set the default command (adjust as needed)
CMD ["bash"]


EOF

# --- docker-compose.yml ---
cat > ${ROOT}/docker-compose.yml << 'EOF'


services:
  base:
    image: open5gs-base:latest
  mongodb:
    image: mongo:5.0
    container_name: mongodb
    volumes:
      - mongo_data:/data/db
    networks:
      - core-net
    ports:
      - "27018:27018"

  nrf:
    build: ./nrf
    depends_on:
      - base
      - mongodb
    networks:
      - core-net
    environment:
      - LD_LIBRARY_PATH=/open5gs/lib:/open5gs/lib/x86_64-linux-gnu

  udm:
    build: ./udm
    depends_on:
      - mongodb
      - nrf
    networks:
      - core-net
    environment:
      - LD_LIBRARY_PATH=/open5gs/lib:/open5gs/lib/x86_64-linux-gnu
  
  ausf:
    build: ./ausf
    depends_on:
      - mongodb
      - nrf
      - udm
    networks:
      - core-net

  pcf:
    build: ./pcf
    depends_on:
      - mongodb
      - nrf
      - udm
    networks:
      - core-net

  amf:
    build: ./amf
    depends_on:
      - mongodb
      - nrf
      - udm
    networks:
      - core-net

  smf:
    build: ./smf
    depends_on:
      - mongodb
      - nrf
      - amf
      - udm
    networks:
      - core-net

  upf:
    build: ./upf
    privileged: true
    depends_on:
      - smf
      - nrf
      - mongodb
    devices:
      - /dev/net/tun
    networks:
      - core-net


volumes:
  mongo_data:

networks:
  core-net:
    driver: bridge


EOF

# --- README.md ---
cat > ${ROOT}/README.md << 'EOF'
# Open5GS v2.7.6 SA — Dockerized

This repository contains Dockerfiles, configuration, and a \`docker-compose.yml\` setup for running **Open5GS v2.7.6** in **5G Standalone (SA)** mode.

## Structure

- \`base/\` — common build base (build Open5GS and share artifacts)  
- One directory per NF (NRF, AMF, SMF, UPF, UDM, UDR, AUSF, PCF)  
- Each NF directory has a \`Dockerfile\` and its \`config.yaml\`  
- \`docker-compose.yml\` — orchestration file  
- \`README.md\` — this file  

## Usage

1. Run \`docker-compose up --build\` after adjusting configs.  
2. Monitor NF logs: \`docker-compose logs -f <nfname>\`  
3. Adapt config files (e.g. PLMN, interface IPs, slices, routing).  

## Tips & Caveats

- You may need “wait-for” logic so NFs only start once dependencies are ready.  
- For UPF, forwarding to external networks may require extra capabilities (e.g. \`--cap-add=NET_ADMIN\`) or host network settings.  
- Ensure Docker/host enables IP forwarding (e.g. \`sysctl net.ipv4.ip_forward=1\`).  
- Logs go to stdout / stderr — use \`docker logs\` or \`docker-compose logs\`.
EOF

# --- Function to generate NF files ---
generate_nf() {
  nf=$1
  port_sbi=$2
  extra_expose=$3
  config_content="$4"

  # Create config.yaml
  echo -e "${config_content}" > ${ROOT}/${nf}/config.yaml

  # Create Dockerfile
  cat > ${ROOT}/${nf}/Dockerfile << EOF
FROM base AS builder

FROM ubuntu:22.04

RUN apt-get update && apt-get install -y --no-install-recommends \\
      libsctp1 \\
      libssl3 \\
      libnghttp2-14 \\
      libmongoc-1.0-0 \\
      curl \\
      ca-certificates \\
    && rm -rf /var/lib/apt/lists/*

WORKDIR /open5gs

COPY --from=builder /opt/open5gs/build/${nf} /open5gs/${nf}
COPY ./config.yaml /open5gs/config.yaml

EXPOSE ${port_sbi} ${extra_expose}

HEALTHCHECK --interval=30s --timeout=5s \\
  CMD curl -f http://localhost:${port_sbi}/health || exit 1

ENTRYPOINT ["/open5gs/${nf}", "-c", "/open5gs/config.yaml"]
EOF
}

# Generate for each NF

# NRF
generate_nf "nrf" "8000" "8940" "\
nrf:\n\
  sbi:\n\
    addr: nrf\n\
    port: 8000\n\n\
logging:\n\
  file: /var/log/open5gs/nrf.log\n\
  level: info"

# AMF
generate_nf "amf" "8000" "38412 8805" "\
nrf:\n\
  addr: nrf\n\
  port: 8000\n\
amf:\n\
  sbi:\n\
    addr: amf\n\
    port: 8000\n\
ngap:\n\
  addr: 0.0.0.0\n\
  port: 38412\n\
n1:\n\
  addr: 0.0.0.0\n\
  port: 8805\n\
udm:\n\
  addr: udm\n\
  port: 8000\n\
ausf:\n\
  addr: ausf\n\
  port: 8000\n\
smf:\n\
  addr: smf\n\
  port: 8000"

# SMF
generate_nf "smf" "8000" "2152" "\
nrf:\n\
  addr: nrf\n\
  port: 8000\n\
smf:\n\
  sbi:\n\
    addr: smf\n\
    port: 8000\n\
n4:\n\
  addr: upf\n\
  port: 2152\n\
udm:\n\
  addr: udm\n\
  port: 8000\n\
pcf:\n\
  addr: pcf\n\
  port: 8000"

# UPF
generate_nf "upf" "8805" "2152" "\
upf:\n\
  pfcp:\n\
    addr: upf\n\
    port: 8805\n\
gtpu:\n\
  addr: 0.0.0.0\n\
  port: 2152\n\
smf:\n\
  addr: smf\n\
  port: 8000"

# UDM
generate_nf "udm" "8000" "" "\
nrf:\n\
  addr: nrf\n\
  port: 8000\n\
udm:\n\
  sbi:\n\
    addr: udm\n\
    port: 8000\n\
udr:\n\
  addr: udr\n\
  port: 8000"

# UDR
generate_nf "udr" "8000" "" "\
nrf:\n\
  addr: nrf\n\
  port: 8000\n\
udr:\n\
  sbi:\n\
    addr: udr\n\
    port: 8000"

# AUSF
generate_nf "ausf" "8000" "" "\
nrf:\n\
  addr: nrf\n\
  port: 8000\n\
ausf:\n\
  sbi:\n\
    addr: ausf\n\
    port: 8000\n\
udm:\n\
  addr: udm\n\
  port: 8000"

# PCF
generate_nf "pcf" "8000" "" "\
nrf:\n\
  addr: nrf\n\
  port: 8000\n\
pcf:\n\
  sbi:\n\
    addr: pcf\n\
    port: 8000\n\
udm:\n\
  addr: udm\n\
  port: 8000\n\
udr:\n\
  addr: udr\n\
  port: 8000"

echo "Zipping into ${ZIPNAME} ..."
cd ${ROOT}
zip -r "../${ZIPNAME}" ./*
cd ..

echo "Done."
echo "Directory '${ROOT}' created, and zip '${ZIPNAME}' generated."

