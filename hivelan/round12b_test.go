package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// 作废请求是 POST，必须能过对方门卫的「只接受 JSON」检查（第 12 轮实测发现被 415 挡掉）。
func TestPeerVoidRequestPassesJSONGate(t *testing.T) {
	var got int
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-HiveLAN-Peer") != "1" || (r.Method == "POST" && !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json")) {
			got = 415
			w.WriteHeader(415)
			return
		}
		got = 200
		w.Write([]byte(`{"voided":true}`))
	}))
	defer srv.Close()
	for _, m := range []string{"GET", "POST"} {
		resp, err := http.DefaultClient.Do(peerRequest(context.Background(), m, srv.URL+"/peer/requests/web-x/void"))
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if got != 200 {
			t.Fatalf("%s 被门卫挡掉了", m)
		}
	}
}
