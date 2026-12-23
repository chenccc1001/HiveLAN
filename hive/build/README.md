# HiveLAN 打包与发布

## HiveLAN 安装包

发版分两步。先在待发布的提交中更新 `hive/VERSION`，由发布工作流用运行时清单打包。工作流会核对标签和版本，并确认固定提交上的两份入网脚本和包内一致。等 Release 上的安装包可以下载后，再把安装说明中 Mac 和 Windows 两条命令的下载地址和 SHA-256 一起更新。每条地址里的标签和文件名各有一处版本号。更新安装说明只需提交文档。发布工作流是 [hive-release.yml](../../.github/workflows/hive-release.yml)，安装说明在 [hive/README.md](../README.md) 末尾的折叠块「给 AI 助手的安装和卸载步骤」里。

从 Release 下载实际发布的归档，用 `shasum -a 256 hive-<版本>.tar.gz` 核对发行说明中的摘要。两条安装命令都填这个值。本地试打包的摘要不能填到发布说明里，工作流将提交号写入包内的 `SOURCE`，归档也包含文件元数据。

新包发布前可在临时目录演练。以下命令从仓库根目录运行，仅在临时副本改版本号，归档写到 `$work`。

```bash
work=$(mktemp -d)
(
  set -o pipefail
  revision=$(git rev-parse HEAD) &&
  git archive "$revision" hive | tar -xf - -C "$work" &&
  cd "$work" &&
  printf '%s\n' 0.4.1 >hive/VERSION &&
  printf '%s\n' chenccc1001/HiveLAN "$revision" >hive/SOURCE &&
  COPYFILE_DISABLE=1 tar -czf hive-0.4.1.tar.gz -T hive/build/runtime-files.txt hive/SOURCE &&
  shasum -a 256 hive-0.4.1.tar.gz
)
```

## 为两种 Mac 构建 Tailscale 下载包

维护者在一台 Mac 上就能编出两份包。Apple 芯片用 `arm64`，Intel 用 `amd64`（系统显示为 `x86_64`）。每份包的顶层只有客户端 `tailscale` 和后台程序 `tailscaled`。构建过程不会安装或启动服务，使用下载包的电脑无需准备 Go。

### 准备 Go

默认构建 [Tailscale 1.106.7](https://github.com/tailscale/tailscale/releases/tag/v1.106.7)，[go.mod](https://github.com/tailscale/tailscale/blob/v1.106.7/go.mod) 指定 Go 1.27.4。需要 Git、网络和 macOS 自带的 Bash。已有对应版本的 Go 可以跳过这一步。

以下命令给 Apple 芯片的 Mac 下载 [Go 官方压缩包](https://go.dev/dl/#go1.27.4)，先核对官网公布的 SHA256，再解压到用户目录。无需管理员权限，也不改 shell 配置。如果目标目录已存在，先检查其中的 Go 版本，避免覆盖。

```bash
(
  work=$(mktemp -d) && cd "$work" || exit 1
  curl -fSL https://go.dev/dl/go1.27.4.darwin-arm64.tar.gz -o go.tar.gz &&
  printf '%s\n' '91a44a2b8a716600ad94a4f143e156116620db8828086a6e3602291be9bd0bb4  go.tar.gz' |
    shasum -a 256 -c - &&
  mkdir -p "$HOME/.local" && mkdir "$HOME/.local/go-1.27.4" &&
  tar -xzf go.tar.gz -C "$HOME/.local/go-1.27.4" --strip-components 1 &&
  "$HOME/.local/go-1.27.4/bin/go" version
)
```

Intel 构建机尚未实测。请从同一下载页选 `darwin-amd64` 并换用该文件的 SHA256。

### 构建和校验

在仓库根目录运行。第一次要下载依赖，可能需要几分钟。

```bash
bash hive/build/build-tailscale.sh
```

输出在 `~/hive-build-out/`。同版本重建会替换同名包，`SHA256SUMS` 只列出本次的两份包。另有上游许可原文 `Tailscale-LICENSE.txt`，供发布时使用。

```bash
cd "$HOME/hive-build-out" && shasum -a 256 -c SHA256SUMS
```

两项都应显示 `OK`。下载单个包时，用 `shasum -a 256 文件名` 和同一 Release 清单中对应文件的值比对。校验可以发现文件损坏，仍需确认发布来源可信。

下面以 Apple 芯片为例，在新目录里查看包的内容、架构和版本。不要单独运行 `./tailscaled`。

```bash
(
  work=$(mktemp -d) && cd "$work" || exit 1
  tar -xzvf "$HOME/hive-build-out/tailscaled-1.106.7-darwin-arm64.tar.gz" &&
  file tailscale tailscaled &&
  lipo -info tailscale && lipo -info tailscaled &&
  ./tailscale version && ./tailscaled --version
)
```

本地实测 1.106.7 时，同一台 Apple 芯片 Mac 上两次构建的两份包分别得到相同的 SHA256。`file` 和 `lipo` 确认了两种架构。上面两个版本命令都输出 `1.106.7` 和 `1.106.7-td2641f8fb`。Intel 包已在 GitHub 的 Intel Mac 上实际运行过。

### 版本和复现

指定版本时用 `bash hive/build/build-tailscale.sh 1.106.7`，不加 `v`。脚本取上游对应的 Git 标签，检查 `VERSION.txt`，打印源码提交号。默认版还会核对固定提交。脚本优先查找 `~/.local/go-<版本>/bin/go`，否则使用 PATH 中的 Go，通过 `GOTOOLCHAIN` 选择源码要求的版本，可能触发工具链下载。

脚本设置 `CGO_ENABLED=0`，调用上游 [build_dist.sh](https://github.com/tailscale/tailscale/blob/v1.106.7/build_dist.sh) 的 `--strip` 模式。上游使用 `-trimpath` 去掉本机路径，通过 `mkversion` 和链接参数写入长短版本号。打包固定文件顺序、权限、属主和时间，并用 `gzip -n` 省去原文件名和时间。跨系统或不同压缩器版本的逐字节一致性尚未实测。

更新默认值时，先核对[上游正式发布页](https://github.com/tailscale/tailscale/releases/latest)和对应的 `go.mod`。用以下命令查看标签指向的提交，带 `^{}` 的行是附注标签解引用后的提交。同步修改脚本里的 `default_version`、`default_commit`、工作流的默认版本和 Go 版本，以及上面的示例和校验值。

```bash
git ls-remote https://github.com/tailscale/tailscale.git 'refs/tags/v1.106.7' 'refs/tags/v1.106.7^{}'
```

### 手动发布

在 GitHub Actions 选择「发布 macOS Tailscale 下载包」，点 Run workflow，选择可信分支并填写版本号。

工作流运行同一构建脚本，分别在 Apple 芯片和 Intel 的 Mac 上检查架构和版本。两边都通过后，发布任务再次校验并创建 `tailscale-1.106.7` 这样的 Release，附上两份包和 `SHA256SUMS`，把上游许可放入说明。同名 Release 已存在时创建会失败，不会覆盖旧包。

下载地址为 `<HIVE_RELEASE_BASE>/tailscale-<版本>/tailscaled-<版本>-darwin-<架构>.tar.gz`，清单在同目录。这里的基址以 `/releases/download` 结尾。安装成系统服务、加入网络已在 GitHub 的临时 Mac 上走通，整台电脑重启后的行为尚未实测。
