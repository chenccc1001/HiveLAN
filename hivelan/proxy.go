package main

// 中国网络环境：代理软件（Clash、FlClash、Surge 等）的"虚拟网卡 + 假 IP"模式会把域名解析成 198.18.x.x，
// 这时内嵌网络连 Tailscale 登录服务器会卡住。检测到这种情况就自动改走本机代理软件的端口。

import (
	"fmt"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"time"
)

var fakeIPNet = &net.IPNet{IP: net.IPv4(198, 18, 0, 0), Mask: net.CIDRMask(15, 32)}

// 常见代理软件的本地端口：Clash/FlClash/Clash Verge 7890/7897，Surge 6152，V2RayN 10808/10809，其他 1080/8888
var proxyPorts = []int{7890, 7897, 7891, 6152, 10809, 10808, 1080, 8888, 8080}

func usesFakeIP() bool {
	ips, err := net.LookupIP("controlplane.tailscale.com")
	if err != nil {
		return false
	}
	for _, ip := range ips {
		if fakeIPNet.Contains(ip) {
			return true
		}
	}
	return false
}

// findLocalProxy 找一个能用的本机 HTTP 代理端口。
func findLocalProxy() string {
	for _, p := range proxyPorts {
		addr := fmt.Sprintf("127.0.0.1:%d", p)
		c, err := net.DialTimeout("tcp", addr, 300*time.Millisecond)
		if err != nil {
			continue
		}
		c.Close()
		pu, _ := url.Parse("http://" + addr)
		hc := &http.Client{Timeout: 8 * time.Second, Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
		resp, err := hc.Get("https://controlplane.tailscale.com/key?v=100")
		if err == nil {
			resp.Body.Close()
			if resp.StatusCode == 200 {
				return "http://" + addr
			}
		}
	}
	return ""
}

// autoProxy 在启动内嵌网络之前调用。用户自己设了代理环境变量就不动。返回使用的代理（没有则为空）。
func autoProxy() string {
	for _, k := range []string{"HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"} {
		if os.Getenv(k) != "" {
			return ""
		}
	}
	if !usesFakeIP() {
		return ""
	}
	p := findLocalProxy()
	if p == "" {
		log.Printf("检测到代理软件的假 IP 模式，但没找到能用的本机代理端口；如果一直登录不上，请关掉代理软件的虚拟网卡模式")
		return ""
	}
	os.Setenv("HTTPS_PROXY", p)
	os.Setenv("HTTP_PROXY", p)
	os.Setenv("NO_PROXY", "127.0.0.1,localhost")
	log.Printf("检测到代理软件的假 IP 模式，连接 Tailscale 服务器改走本机代理 %s", p)
	return p
}
