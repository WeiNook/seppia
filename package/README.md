# `package/` — CUDA 13.1 (cu131) deliverables

Everything in this folder builds the **CUDA 13.1** variant of seppia:

| file | what it is |
| --- | --- |
| `Dockerfile` | multi-stage Linux image: CUDA 13.1 devel build stage + CUDA 13.1 runtime stage |
| `DEPLOY-OFFLINE-WINDOWS.md` | 离线 Windows 部署手册：前置检查、模型摆放、启动参数、计划任务、排错 |
| `start-seppia.cmd` | Windows 启动器：拼参数、写 `logs\seppia.log`、启动时轮转上一次日志 |
| `README.md` | this file |
| *build outputs* | produced by the workflow on the runner (`package/*` is git-ignored) |

The workflow that produces them is [`.github/workflows/package-cu131.yml`](../.github/workflows/package-cu131.yml).

## Trigger the build

Actions → **Package CUDA 13.1 (Windows + Linux Docker)** → *Run workflow*.

| input | effect |
| --- | --- |
| `push_ghcr` | also push the image to `ghcr.io/<owner>/<repo>:cu131` |
| `publish_release` | attach `package/*` to a GitHub Release (only when the ref is a `v*` tag) |

Pushing a `v*-cu131` tag runs it automatically and publishes a Release.

## What the run puts in `package/`

| artifact file | notes |
| --- | --- |
| `seppia-windows-x86_64-cu131.zip` | `bin\seppia.exe` + `bin\cudart64_13.dll` + `bin\cublasLt64_13.dll`, `LICENSE`, `THIRD_PARTY_NOTICES.txt` — same layout as the official release zip, so unzip into any directory and run `bin\seppia.exe` |
| `seppia-linux-x86_64-cu131.tar.gz` | install tree extracted from the image: `bin/seppia`, `lib/libcudart.so.13`, `lib/libcublasLt.so.13`, `LICENSE`. RPATH is `$ORIGIN/../lib`, so it only needs a CUDA 13.x **driver** on the host |
| `seppia-linux-docker-cu131.tar.gz` | `docker load`-able image archive built from `package/Dockerfile` |
| `docker-image-inspect.json`, `docker-doctor.json` | image metadata + `seppia doctor --json` captured inside the image (proves `cuda_toolkit: 13.1`) |
| `SHA256SUMS.txt`, `MANIFEST.txt`, `MANIFEST-windows-cu131.txt`, `MANIFEST-linux-docker-cu131.txt` | checksums and build provenance |

The combined artifact is named **`seppia-cu131-package`** on the run page; the same files are also attached to the Release when publishing.

## Windows package

- Fatbin targets `sm_86` (RTX 3090), `sm_89` (RTX 4090) and `sm_120` (RTX 5090).
- Built with CUDA Toolkit **13.1.1**, so it needs an **R580+ / CUDA 13.x** driver.
- Ships `cudart64_13.dll` and `cublasLt64_13.dll` next to the exe; no CUDA toolkit install required on the target machine. The MSVC 2015-2022 x64 runtime must be present (the same requirement as the official `cu134` zip).
- Verify a fresh extraction with:

  ```powershell
  .\bin\seppia.exe --help
  .\bin\seppia.exe doctor --json
  ```

## Linux Docker image

```bash
docker load -i seppia-linux-docker-cu131.tar.gz

docker run --gpus all --rm seppia:cu131 --version

docker run --gpus all --rm -p 8003:8003 \
  -v /path/to/models:/models \
  seppia:cu131 serve /models/Qwen4-35B-A3B/UD-IQ4_XS --host 0.0.0.0 --port 8003
```

The image is `nvidia/cuda:13.1.0-runtime-ubuntu24.04` based: `cudart`, `libcublas` and `libcublasLt` come from the base image, the binary is the only seppia payload at `/opt/seppia/bin/seppia`. Requires the NVIDIA Container Toolkit (`--gpus all`).

Build it yourself:

```bash
docker build -f package/Dockerfile -t seppia:cu131 .
# optional: docker build -f package/Dockerfile --build-arg CUDA_ARCHITECTURES="89" -t seppia:sm89 .
```

## Rebuilding the Windows package locally

```powershell
# CUDA 13.1 toolkit installed, VS 2022 x64 prompt, Ninja + CMake 3.28+
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release `
  -DCMAKE_CUDA_ARCHITECTURES="86;89;120" `
  -DSEPPIA_BUILD_TESTS=OFF -DSEPPIA_BUILD_CLI=ON
cmake --build build --parallel
cmake --install build --prefix stage
Copy-Item "$env:CUDA_PATH\bin\x64\cudart64_13.dll" stage\bin\
Copy-Item "$env:CUDA_PATH\bin\x64\cublasLt64_13.dll" stage\bin\
Compress-Archive -Path stage\bin, stage\LICENSE, stage\THIRD_PARTY_NOTICES.txt `
  -DestinationPath package\seppia-windows-x86_64-cu131.zip -Force
```

## `cu131` versus `cu134`

`L2::cache_hint` (and therefore `SEPPIA_L2_HINTS`) is enabled only from CUDA 13.4, because 13.1/13.2/13.3 left `cache_hint` operands uninitialized on some fills ([`src/kernels/common/l2.cuh`](../src/kernels/common/l2.cuh)). A `cu131` build is functionally complete, but `seppia doctor` reports `l2_hints: off (built with CUDA 13.1, needs 13.4+)`. If a 13.4+ toolkit is available, prefer the `cu134` release, which keeps L2 hints on.
