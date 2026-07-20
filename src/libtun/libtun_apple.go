//go:build darwin || ios

package libtun

import "fmt"

// Packet Tunnel extensions on Apple platforms run Tun2SocksKit next to the
// Go proxy core. Importing the Go tun2socks implementation here would pull in
// Linux-only gVisor raw-file code and is architecturally incorrect: Apple owns
// the virtual interface and exposes it through NetworkExtension.
func Start(_ int, _ string) error {
	return fmt.Errorf("Go libtun is unavailable on Apple platforms")
}

func Stop() {}

func IsStarted() bool { return false }
