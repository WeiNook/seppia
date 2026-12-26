# `package/` — CUDA 13.1 (cu131) deliverables

Everything in this folder builds the **CUDA 13.1** variant of seppia (**v0.8.5** at the time of writing; the
workflow reads the version from `include/seppia/types.h` and stamps it into every file name and image tag):

| file | what it is |
| --- | --- |
| `Dockerfile` | multi-stage Linux image: CUDA 13.1 devel build stage + CUDA 13.1 runtime stage |
| `Dockerfile.build` | offline **build-environment** image (CUDA 13.1 devel + GCC/CMake/Ninja, shareable with Strata builds) |
| `BUILD-ENV.md` | seppia vs Strata 编译环境对比、复用结论、编译环境镜像的导出与内网使用步骤 |
| `DEPLOY-OFFLINE-WINDOWS.md` | 离线 Windows 部署手册：前置检查、模型摆放、启动参数、计划任务、排错 |
| `start-seppia.cmd` | Windows 启动器：拼参数、写 `logs\seppia.log`、启动时轮转上一次日志 |
| `README.md` | this file |
| *build outputs* | produced by the workflow on the runner (`package/*` is git-ignored) |

The workflow that produces them is [`.github/workflows/package-cu131.yml`](../.github/workflows/package-cu131.yml).

## Trigger the build

Actions → **Package CUDA 13.1 (Windows + Linux Docker)** → *Run workflow* (branch `main`).

| input | effect |
| --- | --- |
| `push_ghcr` | also push the image to GHCR as `ghcr.io/<owner>/<repo>:cu131-v<version>` and `:cu131` |
| `publish_release` | attach `package/*` to a GitHub Release (only when the ref is a `v*` tag) |

Pushing a `v*-cu131` tag runs it automatically and publishes a Release.

## What the run puts in `package/`

| artifact file | notes |
| --- | --- |
| `seppia-windows-x86_64-cu131-v0.8.5.zip` | `bin\seppia.exe` + `bin\cudart64_13.dll` + `bin\cublasLt64_13.dll`, `LICENSE`, `THIRD_PARTY_NOTICES.txt`, plus `DEPLOY-OFFLINE-WINDOWS.md` and `start-seppia.cmd` — same layout as the official release zip, so unzip into any directory and run `bin\seppia.exe` |
| `seppia-linux-x86_64-cu131-v0.8.5.tar.gz` | install tree extracted from the image: `bin/seppia`, `lib/libcudart.so.13`, `lib/libcublasLt.so.13`, `LICENSE`, `THIRD_PARTY_NOTICES.txt`. RPATH is `$ORIGIN/../lib`, so it only needs a CUDA 13.x **driver** on the host |
| `seppia-linux-docker-cu131-v0.8.5.tar.gz` | `docker load`-able image archive built from `package/Dockerfile`; loads as `seppia:cu131-v0.8.5` (alias `seppia:cu131`). **Over 2 GiB**, so it is not attached to the GitHub Release (2 GiB per-asset limit) — get it from the Actions artifact `seppia-cu131-package` or GHCR (`push_ghcr`) |
| `docker-image-inspect.json`, `docker-doctor.json`, `windows-doctor.json` | image metadata + `seppia doctor --json` captured from the image and the staged Windows exe |
| `SHA256SUMS.txt`, `MANIFEST.txt`, `MANIFEST-windows-cu131.txt`, `MANIFEST-linux-docker-cu131.txt` | checksums and build provenance |

The combined artifact is named **`seppia-cu131-package`** on the run page. Pushing a tag matching `v*-cu131`
(e.g. `v0.8.5-cu131`) runs the workflow and also publishes a GitHub Release with the Windows zip,
the Linux native tarball, checksums and manifests (everything except the > 2 GiB Docker archive).

## Windows package

- Fatbin targets `sm_86` (RTX 3090), `sm_89` (RTX 4090) and `sm_120` (RTX 5090).
- Built with CUDA Toolkit **13.1.1**, so it needs an **R580+ / CUDA 13.x** driver.
- Ships `cudart64_13.dll` and `cublasLt64_13.dll` next to the exe; no CUDA toolkit install required on the target machine. The MSVC 2015-2022 x64 runtime must be present (the same requirement as the official `cu134` zip).
- Verify a fresh extraction with:

  ```powershell
  .\bin\seppia.exe --version    # seppia v0.8.5
  .\bin\seppia.exe --help
  .\bin\seppia.exe doctor --json
  ```

## Linux Docker image

```bash
# load the archive produced by the workflow (gzip is auto-detected)
docker load -i seppia-linux-docker-cu131-v0.8.5.tar.gz
docker images seppia          # seppia:cu131-v0.8.5 and seppia:cu131
docker run --rm --gpus all seppia:cu131-v0.8.5 --version

# preflight: GPU visible inside the container + model tree complete
docker run --rm --gpus all -v /srv/models:/models:ro \
  seppia:cu131-v0.8.5 doctor /models/Qwen4-35B-A3B/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf
```

Run the server. **Every path in the command is a container path**, so mount the model tree
once and refer to it under `/models`:

```bash
docker run -d --name seppia --restart unless-stopped \
  --gpus all -p 8003:8003 \
  -e TZ=Asia/Shanghai \
  -v /srv/models:/models:ro \
  -v /srv/seppia-cache:/root/.cache/seppia \
  seppia:cu131-v0.8.5 serve \
    /models/Qwen4-35B-A3B/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf \
    --host 0.0.0.0 --port 8003 --ctx 32768 --drafter dflash2 \
    --vision-path /models/Qwen4-35B-A3B/UD-Q4_K_M/mmproj-BF16.gguf \
    --top-p 0.95 --top-k 20
```

- `--host 0.0.0.0` is mandatory inside a container: the default `127.0.0.1` is not reachable
  through `-p`.
- `--drafter dflash2` discovers `/models/.../UD-Q4_K_M/dflash2` on its own; `--drafter-path`,
  `--ple-path` and `--vision-path` must use container paths too.
- Logs, including `[seppia:perf]` telemetry, go to stderr: `docker logs -f seppia`.
- `:ro` on the model mount is correct (weights are `mmap`ed read-only); the cache volume keeps
  `~/.cache/seppia` across restarts. Do not pass `--ple-path` for Qwen4: the n-gram table is
  already in the checkpoint and a second copy fails with `duplicate tensor`.
- `--gpus all` needs the NVIDIA Container Toolkit. If it reports "could not select device
  driver", configure the toolkit or fall back to `--runtime=nvidia -e NVIDIA_VISIBLE_DEVICES=all`.
  Pin one card with `--gpus '"device=0"'`.

The image is `nvidia/cuda:13.1.0-runtime-ubuntu24.04` based: `cudart`, `libcublas` and `libcublasLt` come from the base image, the binary is the only seppia payload at `/opt/seppia/bin/seppia` (`LICENSE` and `THIRD_PARTY_NOTICES.txt` sit next to it; SDK headers/libs are stripped). Requires the NVIDIA Container Toolkit (`--gpus all`).

Build it yourself:

```bash
docker build -f package/Dockerfile --build-arg SEPPIA_VERSION=0.8.5 -t seppia:cu131-v0.8.5 .
# optional: docker build -f package/Dockerfile --build-arg CUDA_ARCHITECTURES="89" -t seppia:sm89 .
```

## v0.8.5 notes (vs the earlier v0.8.1 cu131 build)

- Default KV for Qwen4 on `sm_86` (A4000/3090) is now `int8` (was auto-forced to `seal2` on tight 16 GB VRAM). Pass `--quant kv=seal2` (or the new `seal3` / `seal42` / `seal4`) explicitly if you want the smaller cache; check the live value in `/v1/stats` → `.kv.format` or the `[seppia:perf]` line.
- Vision is split into a mode and a path: use `--vision-path <mmproj.gguf>` (alias `--mmproj`) instead of `--vision <path>`; `--vision dynamic` streams the tower from host RAM instead of keeping it resident.
- Sampling defaults now also read GGUF `general.sampling.*` metadata; check the startup line `sampling defaults [...]`. If it still shows `top_p=1 top_k=0`, add `--top-p 0.95 --top-k 20` for the official Qwen thinking recipe.
- `doctor --json` exits `1` on a machine with no visible GPU (still prints the full JSON); `0` when healthy.
- New KV formats for Qwen4: `seal42` and `seal3` (both ~3.4 bit, between `seal4` at 4.41 bit and `seal2` at 2.41 bit); `--moe-host-mb` has a new canonical name `--moe-host-budget` (old flag still accepted).
- **Local CUDA 13.1 compat patch**: `src/kernels/common/arch.cuh` now enables the `cvt.rn.bf16x2.e2m1x2` Blackwell conversion only on CUDA **13.2+** (upstream gated it at 13.1, but 13.1.1 ptxas rejects it with `Unexpected instruction types specified for 'cvt'`). On 13.1 the build uses the existing `cvt.rn.f16x2.e2m1x2` fallback path instead.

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
  -DestinationPath package\seppia-windows-x86_64-cu131-v0.8.5.zip -Force
```

## `cu131` versus `cu134`

`L2::cache_hint` (and therefore `SEPPIA_L2_HINTS`) is enabled only from CUDA 13.4, because 13.1/13.2/13.3 left `cache_hint` operands uninitialized on some fills ([`src/kernels/common/l2.cuh`](../src/kernels/common/l2.cuh)). A `cu131` build is functionally complete, but `seppia doctor` reports `l2_hints: off (built with CUDA 13.1, needs 13.4+)`. If a 13.4+ toolkit is available, prefer the `cu134` release, which keeps L2 hints on.
