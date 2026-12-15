package main

// 中国网络环境：代理软件（Clash、FlClash、Surge 等）的"虚拟网卡 + 假 IP"模式会把域名解析成 198.18.x.x，
// 这时内嵌网络连 Tailscale 登录服务器会卡住。检测到这种情况就自动改走本机代理软件的端口。
// 自动设的代理只给 HiveLAN 自己连网用，不会传给 agent 和 git（见 agentEnv）。

import (
	"context"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
)

var fakeIPNet = &net.IPNet{IP: net.IPv4(198, 18, 0, 0), Mask: net.CIDRMask(15, 32)}

// 常见代理软件的本地端口：Clash/FlClash/Clash Verge 7890/7897，Surge 6152，V2RayN 10808/10809，其他 1080/8888
var proxyPorts = []int{7890, 7897, 7891, 6152, 10809, 10808, 1080, 8888, 8080}

// autoProxyVars 记录 HiveLAN 自己加的环境变量，启动 agent 时要去掉。
var autoProxyVars = map[string]bool{}

func usesFakeIP(ctx context.Context) bool {
	ips, err := net.DefaultResolver.LookupIPAddr(ctx, "controlplane.tailscale.com")
	if err != nil {
		return false
	}
	for _, ip := range ips {
		if fakeIPNet.Contains(ip.IP) {
			return true
		}
	}
	return false
}

// findLocalProxy 同时试所有常见端口，返回第一个真能连上 Tailscale 服务器的。
func findLocalProxy(ctx context.Context) string {
	found := make(chan string, len(proxyPorts))
	for _, p := range proxyPorts {
		addr := fmt.Sprintf("127.0.0.1:%d", p)
		go func() {
			c, err := net.DialTimeout("tcp", addr, 300*time.Millisecond)
			if err != nil {
				found <- ""
				return
			}
			c.Close()
			pu, _ := url.Parse("http://" + addr)
			hc := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
			req, _ := http.NewRequestWithContext(ctx, "GET", "https://controlplane.tailscale.com/key?v=100", nil)
			resp, err := hc.Do(req)
			if err == nil {
				resp.Body.Close()
				if resp.StatusCode == 200 {
					found <- "http://" + addr
					return
				}
			}
			found <- ""
		}()
	}
	for range proxyPorts {
		select {
		case p := <-found:
			if p != "" {
				return p
			}
		case <-ctx.Done():
			return ""
		}
	}
	return ""
}

// autoProxy 在启动内嵌网络之前调用，最多花 6 秒。用户自己设了代理就不动。返回启用的代理（没有则为空）。
func autoProxy() string {
	for _, k := range []string{"HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"} {
		if os.Getenv(k) != "" {
			return ""
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	if !usesFakeIP(ctx) {
		return ""
	}
	p := findLocalProxy(ctx)
	if p == "" {
		log.Printf("检测到代理软件的假 IP 模式，但没找到能用的本机代理端口")
		return "not_found"
	}
	setAuto := func(k, v string) { os.Setenv(k, v); autoProxyVars[k] = true }
	setAuto("HTTPS_PROXY", p)
	setAuto("HTTP_PROXY", p)
	np := "127.0.0.1,localhost"
	if old := os.Getenv("NO_PROXY"); old != "" {
		np = old + "," + np // 保留用户原来的例外规则
	}
	setAuto("NO_PROXY", np)
	log.Printf("检测到代理软件的假 IP 模式，HiveLAN 连网改走本机代理 %s", p)
	return p
}

// cleanEnv 去掉 HiveLAN 自己加的代理变量，再加上更完整的 PATH 和"正在接活"的标记。
func cleanEnv(extra ...string) []string {
	var env []string
	for _, e := range os.Environ() {
		k := e[:strings.IndexByte(e, '=')+1]
		k = strings.TrimSuffix(k, "=")
		if autoProxyVars[k] || k == "PATH" || k == "HIVELAN_JOB" {
			continue
		}
		env = append(env, e)
	}
	env = append(env, "PATH="+strings.Join(searchPath(), ":"))
	return append(env, extra...)
}
