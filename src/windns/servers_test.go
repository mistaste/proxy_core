package windns

import (
	"reflect"
	"strings"
	"testing"
)

func TestNormalizeServersFallback(t *testing.T) {
	want := []string{"1.1.1.1", "1.0.0.1"}
	got, err := NormalizeServers(nil)
	if err != nil {
		t.Fatalf("NormalizeServers(nil): %v", err)
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("fallback = %v, want %v", got, want)
	}

	got[0] = "8.8.8.8"
	again, err := NormalizeServers(nil)
	if err != nil {
		t.Fatalf("NormalizeServers(nil), second call: %v", err)
	}
	if !reflect.DeepEqual(again, want) {
		t.Fatalf("fallback was mutated: %v", again)
	}
}

func TestNormalizeServersPreservesOrderAndDeduplicates(t *testing.T) {
	want := []string{"9.9.9.9", "149.112.112.112"}
	got, err := NormalizeServers([]string{
		"9.9.9.9",
		"149.112.112.112",
		"9.9.9.9",
	})
	if err != nil {
		t.Fatalf("NormalizeServers: %v", err)
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("normalized = %v, want %v", got, want)
	}
}

func TestNormalizeServersRejectsInvalidInput(t *testing.T) {
	tests := []struct {
		name    string
		servers []string
	}{
		{name: "empty entry", servers: []string{""}},
		{name: "leading whitespace", servers: []string{" 1.1.1.1"}},
		{name: "trailing whitespace", servers: []string{"1.1.1.1 "}},
		{name: "command payload", servers: []string{"1.1.1.1 & whoami"}},
		{name: "hostname", servers: []string{"dns.google"}},
		{name: "ipv6", servers: []string{"2606:4700:4700::1111"}},
		{name: "leading zero", servers: []string{"001.001.001.001"}},
		{name: "unspecified", servers: []string{"0.0.0.0"}},
		{name: "loopback", servers: []string{"127.0.0.1"}},
		{name: "link local", servers: []string{"169.254.1.1"}},
		{name: "multicast", servers: []string{"224.0.0.1"}},
		{name: "too many", servers: []string{
			"1.1.1.1", "1.0.0.1", "8.8.8.8", "8.8.4.4", "9.9.9.9",
		}},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			_, err := NormalizeServers(tt.servers)
			if err == nil {
				t.Fatal("expected validation error")
			}
			if strings.Contains(err.Error(), "whoami") {
				t.Fatalf("error unexpectedly echoed an untrusted payload: %v", err)
			}
		})
	}
}
