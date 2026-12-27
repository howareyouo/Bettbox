package adapter

import "testing"

func TestProxyIdentityIgnoresVolatileFields(t *testing.T) {
	base := map[string]any{
		"name":    "A",
		"type":    "vless",
		"server":  "example.com",
		"port":    443,
		"uuid":    "u1",
		"sni":     "edge.example.com",
		"ws-opts": map[string]any{"path": "/x"},
	}
	same := map[string]any{
		"name":               "B",
		"type":               "vless",
		"server":             "example.com",
		"port":               443,
		"uuid":               "u1",
		"sni":                "edge.example.com",
		"ws-opts":            map[string]any{"path": "/x"},
		"udp":                true,
		"skip-cert-verify":   true,
		"client-fingerprint": "chrome",
		"alpn":               []any{"h2"},
		"up":                 "100",
		"down":               "100",
		"smux":               map[string]any{"enabled": true},
	}
	if proxyIdentity(base) == "" {
		t.Fatal("expected non-empty identity")
	}
	if got, want := proxyIdentity(same), proxyIdentity(base); got != want {
		t.Fatalf("volatile fields changed identity: %s != %s", got, want)
	}

	for _, mutate := range []func(map[string]any){
		func(m map[string]any) { m["sni"] = "other.example.com" },
		func(m map[string]any) { m["ws-opts"] = map[string]any{"path": "/y"} },
		func(m map[string]any) { m["port"] = 8443 },
	} {
		changed := make(map[string]any, len(base))
		for k, v := range base {
			changed[k] = v
		}
		mutate(changed)
		if proxyIdentity(changed) == proxyIdentity(base) {
			t.Fatalf("identity did not change for %v", changed)
		}
	}
}
