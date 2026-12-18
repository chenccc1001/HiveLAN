#!/bin/bash
# 在 macOS 上运行。更新默认版时同时核对标签指向的提交，见 README。
main() (
    set -u
    set -o pipefail
    die() {
        printf '构建失败，%s\n' "$1" >&2
        exit 1
    }

    local default_version
    default_version=$(tr -d '[:space:]' <"$(dirname "$0")/../TS_VERSION") || return 1  # 与 install.sh 共用
    local default_commit=d2641f8fb86254fe12d145ff57e6846603ef0257
    local version=${1-$default_version} out="$HOME/hive-build-out"
    local work commit go_version arch bin archive
    if [[ $# -gt 1 || ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        die "请只填一个版本号，例如 $default_version"
    fi
    [[ $(uname -s) == Darwin ]] || die "请在 Mac 上运行，需要系统自带的 tar"
    mkdir -p "$out" || die "无法创建输出目录"
    work=$(mktemp -d "$out/.build.XXXXXXXX") || die "无法创建临时目录"
    trap 'rm -rf "$work"' EXIT

    printf '正在下载 Tailscale %s 源码\n' "$version"
    git init -q "$work/src" && cd "$work/src" || die "请检查 Git 和临时目录"
    git fetch -q --depth=1 https://github.com/tailscale/tailscale.git \
        "refs/tags/v$version:refs/tags/v$version" || die "请检查网络和上游版本号"
    git checkout -q --detach "refs/tags/v$version" || die "无法检出指定版本"
    commit=$(git rev-parse HEAD) || die "无法读取源码提交号"
    if [[ $version == "$default_version" && $commit != "$default_commit" ]]; then
        die "上游标签指向的提交变了，请核实源码"
    fi
    [[ $(cat VERSION.txt) == "$version" ]] || die "源码版本与标签不一致"
    printf '源码提交为 %s\n' "$commit"

    go_version=$(awk '$1 == "go" {print $2; exit}' go.mod) || die "无法读取 go.mod"
    [[ $go_version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "无法确定 Go 版本"
    if [[ -x $HOME/.local/go-$go_version/bin/go ]]; then
        export PATH="$HOME/.local/go-$go_version/bin:$PATH"
    fi
    export GOENV=off GOWORK=off GOFLAGS='' GOTOOLCHAIN="go$go_version"
    export CGO_ENABLED=0 GOOS=darwin GOAMD64=v1 GOARM64=v8.0 TAGS='' TS_USE_TOOLCHAIN=''
    [[ $(go env GOVERSION) == "go$go_version" ]] || die "请按说明准备 Go $go_version"
    go version || die "无法读取 Go 版本"

    for arch in arm64 amd64; do
        printf '正在编译 darwin/%s\n' "$arch"
        bin="$work/$arch"
        mkdir "$bin" || die "无法创建编译目录"
        GOARCH="$arch" ./build_dist.sh --strip -mod=readonly -o "$bin/" \
            ./cmd/tailscale ./cmd/tailscaled || die "$arch 编译失败，请检查依赖下载和 Go 版本"
        archive="tailscaled-$version-darwin-$arch.tar.gz"
        (
            cd "$bin" || exit 1
            chmod 755 tailscale tailscaled || exit 1
            TZ=UTC touch -t 200001010000 tailscale tailscaled || exit 1
            COPYFILE_DISABLE=1 tar --format ustar --uid 0 --gid 0 --uname root --gname wheel \
                -cf - tailscale tailscaled | gzip -n > "$work/$archive"
        ) || die "$arch 打包失败"
    done

    cp LICENSE "$work/Tailscale-LICENSE.txt" || die "无法保留上游许可说明"
    cd "$work" || die "找不到临时目录"
    set -- "tailscaled-$version-darwin-arm64.tar.gz" "tailscaled-$version-darwin-amd64.tar.gz"
    shasum -a 256 "$@" > SHA256SUMS || die "无法生成校验清单"
    mv "$@" Tailscale-LICENSE.txt SHA256SUMS "$out/" || die "无法保存构建结果"
    printf '下载包和 SHA256SUMS 已保存到 %s\n' "$out"
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
