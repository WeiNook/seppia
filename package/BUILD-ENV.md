# seppia 编译环境镜像（内网离线编译）

对应的 Dockerfile 是同目录的 `Dockerfile.build`。

## 1. seppia 与 Strata 的编译环境对比

参照对象：`Strata-0.2.29/tools/docker/Dockerfile.src`（Strata 官方唯一从源码编译的镜像）。

| 项目 | seppia v0.8.5（cu131） | Strata 0.2.29（`Dockerfile.src`） | 是否相同 |
|---|---|---|---|
| 基础系统 | Ubuntu 24.04 x86_64 | Ubuntu 24.04 x86_64 | 相同 |
| CUDA 工具链 | **`nvidia/cuda:13.1.0-devel-ubuntu24.04`**（nvcc 13.1，cu131 包要求） | 默认 `nvidia/cuda:13.0.0-devel-ubuntu24.04`（可用 `--build-arg CUDA_IMAGE=` 覆盖） | **小版本不同** |
| C++ 编译器 | Ubuntu 24.04 自带 GCC 13（`build-essential`） | 同 | 相同 |
| CMake | ≥ 3.28（apt 的 3.28.3 即可） | 3.24 起即可，但实际用 venv 里 `pip` 装的 **4.4.3** | 版本策略不同 |
| Ninja | apt `ninja-build` | venv 里 `pip` 的 `ninja==1.13.2` | 等价 |
| Python | **不需要**（`SEPPIA_BUILD_TESTS=OFF` 时构建完全不用 Python） | **必需**：`python3 python3-venv python3-pip` + `terminal/requirements.txt`（numpy/jinja2/pillow 等运行时包）+ `requirements-build.txt` | **不同** |
| 其他 apt 包 | `pkg-config`、`git`、`ca-certificates` | `git`、`ca-certificates`、`unzip`、`libgomp1`、`libatomic1` | 小差异（可合并） |
| 构建期联网 | **不需要**（`third_party/` 全部内置） | 需要：构建时 `pip install -r terminal/requirements*.txt` | **不同** |
| CUDA 架构 | `86;89;120`（fatbin） | 默认 `75;80;86;89;120`，可选 Hy4/Inkling 等 | 只是参数不同 |
| 产物 | `bin/seppia` 单二进制 + LICENSE | engine 组件包 + Terminal 归档 + 运行镜像 | 不同 |
| 镜像结构 | 单阶段 `Dockerfile`（devel 编译 → runtime 运行） | 多阶段 `Dockerfile.src`（engine-build → terminal → 运行 stage） | 不同 |

要点：

- **共同点**：都是 Ubuntu 24.04 + CUDA devel 镜像 + GCC 13 + CMake(≥3.28) + Ninja 的 C++20/CUDA 工具链，编译 seppia 的核心依赖跟 Strata **基本同一套**。
- **不同点**：seppia 目标工具链是 **CUDA 13.1**（cu131 包），Strata 默认 **CUDA 13.0**；seppia 不需要 Python/pip 包，Strata 构建必须装一堆 pip 依赖（要联网或离线 wheel）；Strata 的镜像是专用多阶段流水线，不是通用编译环境。

## 2. 能否复用 Strata 的镜像？

**不能直接拿 Strata 的镜像来编 seppia**：

1. `tools/docker/Dockerfile` 的成品镜像（`ghcr.io/...:*-cuda*`）只有 Terminal + 预编译 engine 包 + entrypoint，**里面没有 nvcc/CMake**。
2. `tools/docker/Dockerfile.src` 是 **Strata 专用**多阶段构建：
   - 最终运行 stage 同样没有编译器；
   - `engine-build` 中间 stage 默认 CUDA **13.0.0**（不是 seppia cu131 要的 13.1），且依赖 Strata 仓库结构、`STRATA_COMMIT`、`terminal/requirements*.txt`，构建时 `pip install` 需要外网；
   - 只有加 `--build-arg CUDA_IMAGE=nvidia/cuda:13.1.0-devel-ubuntu24.04` 才勉强对齐 CUDA，但仍是 Strata 专用环境，离“干净编译环境”差得远。
3. 如果只是想把 seppia “编出来不看版本”，可以借 `engine-build` stage 凑合（它有 GCC/cmake 4.4.3/ninja），但编译出的会是 **CUDA 13.0** 的二进制，不是 cu131 包，不建议。

**能复用的是“工具链底座”**：新建一张两边共用的编译基础镜像（`Dockerfile.build`），基于 `nvidia/cuda:13.1.0-devel-ubuntu24.04`，装上两边的公共工具（含 Strata 需要的 Python/venv/pip、unzip、libgomp1、libatomic1）。seppia 直接在这张镜像里离线编译；Strata 若以后也要在内网编，可以在这张镜像上再预装/挂载它的 pip 依赖（见下）。

## 3. 构建并导出编译环境镜像（联网机）

```bash
# 在仓库根目录
docker build -f package/Dockerfile.build -t seppia-build:cu131 .
docker save seppia-build:cu131 | gzip -1 > seppia-build-cu131.tar.gz
sha256sum seppia-build-cu131.tar.gz > seppia-build-cu131.tar.gz.sha256
```

需要 `docker` + BuildKit 可联网拉 `nvidia/cuda:13.1.0-devel-ubuntu24.04`；镜像较大（CUDA devel 基础约 6–7 GB），压缩后拷进内网。

## 4. 内网使用

```bash
sha256sum -c seppia-build-cu131.tar.gz.sha256
docker load -i seppia-build-cu131.tar.gz
docker images seppia-build        # seppia-build:cu131

# 把内网 seppia 源码挂进 /src（编译不需要 GPU、不需要网络）
docker run --rm -it \
  -v /srv/seppia:/src -w /src \
  seppia-build:cu131 bash
```

容器内执行（与 `package/README.md` 的本地构建一致）：

```bash
cmake -S . -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_CUDA_ARCHITECTURES="86;89;120" \
  -DSEPPIA_ENABLE_CUDA=ON \
  -DSEPPIA_BUILD_TESTS=OFF \
  -DSEPPIA_BUILD_CLI=ON \
  -DCMAKE_INSTALL_PREFIX="$PWD/stage"
cmake --build build --parallel 2
cmake --install build

# 原生运行包（和 release 里 linux tar 的布局一致）：给安装目录补上 CUDA 运行库
mkdir -p stage/lib
cp -L /usr/local/cuda/lib64/libcudart.so.13 stage/lib/
cp -L /usr/local/cuda/lib64/libcublasLt.so.13 stage/lib/

./stage/bin/seppia --version      # seppia v0.8.5
```

说明：

- **不要开满并行**：v0.8.5 模板实例很多，`--parallel 2`（或 3）更稳，第一次大约 45–90 分钟；机器内存越大越好。可把 `-j 2` 换成本机核数的一半。
- 产物 `stage/` 是 root 所有（容器内默认 root）；想避免宿主机改不动：
  在 `docker run` 里加 `--user "$(id -u):$(id -g)" -e HOME=/tmp`，或构建完在宿主机 `sudo chown -R $(id -u):$(id -g) stage`。
- 容器内有 CUDA devel 的 `libcudart`/`libcublasLt`，可 `ldd ./build/seppia` 检查依赖；拷到别的机器只需上面的 `stage/lib/` + NVIDIA 驱动。
- 需要 Windows 包时还是用 Windows 机器 + CUDA 13.1.1（见 `package/README.md` / `DEPLOY-OFFLINE-WINDOWS.md`）；本镜像只解决 Linux 编译。

## 5. 如果以后要在同一镜像里内网编译 Strata

`Dockerfile.build` 已经预装了 `python3/venv/pip/unzip/libgomp1/libatomic1`，缺的只是 Strata 的 pip 包。两种做法：

**A. 联网机上把依赖打进派生镜像（推荐，内网直接可用）**

```dockerfile
# 例：Dockerfile.strata-build（构建上下文放 Strata 仓库）
FROM seppia-build:cu131
COPY . /src/strata
WORKDIR /src/strata
RUN python3 -m venv /opt/strata-venv \
 && /opt/strata-venv/bin/pip install --no-cache-dir \
      -r terminal/requirements.txt -r terminal/requirements-build.txt
ENV PATH=/opt/strata-venv/bin:${PATH}
```

```bash
docker build -f Dockerfile.strata-build -t strata-build:cu131 /path/to/Strata-0.2.29
docker save strata-build:cu131 | gzip -1 > strata-build-cu131.tar.gz
```

内网用 `strata-build:cu131` 跑 Strata 的 `cmake` 构建（其 `engine/CMakeLists.txt` 只要求 CMake ≥ 3.24，venv 里是 4.4.3）。注意 Strata 官方 `Dockerfile.src` 默认 CUDA 13.0.0，这里改用 13.1.0 属同大版本 13 系列（其 `cuda.cmake` 只区分 `<13.0` / `>=13.0`），但不在上游官方验证矩阵内，需要实测一次；不行就把 `Dockerfile.build` 的 `CUDA_VERSION` 改成 13.0.0 单独出一版给 Strata。

**B. 不改镜像，内网带离线 wheel 仓库**

联网机上 `pip download -r terminal/requirements.txt -r terminal/requirements-build.txt -d wheels/` 拷进内网，构建时 `pip install --no-index --find-links /wheels ...`。更繁琐，不如 A。
