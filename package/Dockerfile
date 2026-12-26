# Seppia Linux image - CUDA 13.1 runtime, fatbin for sm_86 / sm_89 / sm_120.
#
#   docker build -f package/Dockerfile -t seppia:cu131-v0.8.5 .
#   docker run --gpus all -v /models:/models -p 8003:8003 seppia:cu131-v0.8.5 \
#     serve /models/Qwen4-35B-A3B/UD-IQ4_XS --host 0.0.0.0 --port 8003
#
# Build args:
#   CUDA_VERSION        CUDA image tag prefix (default 13.1.0)
#   CUDA_OS             base image flavour   (default ubuntu24.04)
#   CUDA_ARCHITECTURES  fatbin targets       (default 86;89;120)
#   SEPPIA_VERSION      seppia version baked into the OCI label (default 0.8.5)
#
# Note: CUDA 13.1 keeps `L2::cache_hint` disabled at build time (seppia only
# enables it on CUDA 13.4+, see src/kernels/common/l2.cuh); everything else in
# the cu134 build is identical.

ARG CUDA_VERSION=13.1.0
ARG CUDA_OS=ubuntu24.04
ARG SEPPIA_VERSION=0.8.5

# ---------------------------------------------------------------------------
# Stage 1: build the CLI with the CUDA 13.1 devel image (nvcc + cublasLt dev).
# ---------------------------------------------------------------------------
FROM nvidia/cuda:${CUDA_VERSION}-devel-${CUDA_OS} AS builder

ARG CUDA_ARCHITECTURES="86;89;120"

ENV DEBIAN_FRONTEND=noninteractive

# Ubuntu 24.04 ships cmake 3.28.3 (>= the 3.28 minimum) and gcc/g++ 13, which
# are both supported host toolchains for CUDA 13.1.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential \
      cmake \
      ninja-build \
      pkg-config \
      git \
      ca-certificates \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .

# cmake --install also installs the C++ SDK headers/static libs; drop them so
# /opt/seppia only carries the CLI, LICENSE and THIRD_PARTY_NOTICES.txt.
RUN cmake -S . -B /build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_CUDA_ARCHITECTURES="${CUDA_ARCHITECTURES}" \
      -DSEPPIA_ENABLE_CUDA=ON \
      -DSEPPIA_BUILD_TESTS=OFF \
      -DSEPPIA_BUILD_CLI=ON \
      -DCMAKE_INSTALL_PREFIX=/opt/seppia \
 && cmake --build /build --parallel "$(nproc)" \
 && cmake --install /build \
 && rm -rf /opt/seppia/include /opt/seppia/lib /build

# ---------------------------------------------------------------------------
# Stage 2: minimal GPU runtime image (cudart + cuBLAS/cublasLt are in the
# CUDA `runtime` flavour; no nvcc, headers or static libs shipped).
# ---------------------------------------------------------------------------
FROM nvidia/cuda:${CUDA_VERSION}-runtime-${CUDA_OS} AS runtime

ARG CUDA_VERSION=13.1.0
ARG SEPPIA_VERSION=0.8.5

LABEL org.opencontainers.image.title="seppia" \
      org.opencontainers.image.description="Bare-metal C++20/CUDA LLM inference engine - CUDA ${CUDA_VERSION} runtime, fatbin sm_86/sm_89/sm_120" \
      org.opencontainers.image.source="https://github.com/WeiNook/seppia" \
      org.opencontainers.image.version="${SEPPIA_VERSION}" \
      org.opencontainers.image.licenses="BUSL-1.1"

ENV NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=compute,utility \
    SEPPIA_HOME=/opt/seppia \
    PATH=/opt/seppia/bin:${PATH}

COPY --from=builder /opt/seppia /opt/seppia

# Smoke test: this also resolves libcudart/libcublasLt at load time, so a runtime
# image missing cuBLAS fails here instead of at `docker run`. The apt fallback
# only fires if the `runtime` flavour ever stops shipping cublas.
RUN set -eux; \
    if ! /opt/seppia/bin/seppia --version; then \
      apt-get update; \
      apt-get install -y --no-install-recommends libcublas-13-1; \
      rm -rf /var/lib/apt/lists/*; \
    fi; \
    /opt/seppia/bin/seppia --version | grep -qx "seppia v${SEPPIA_VERSION}"; \
    ! ldd /opt/seppia/bin/seppia | grep -q "not found"

WORKDIR /workspace
EXPOSE 8003
ENTRYPOINT ["/opt/seppia/bin/seppia"]
CMD ["--help"]
