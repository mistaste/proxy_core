package windns

import (
	"fmt"
	"net/netip"
	"strings"
)

const MaxServers = 4

var cloudflareFallback = [...]string{"1.1.1.1", "1.0.0.1"}

// NormalizeServers validates DNS resolver addresses before they cross into
// privileged Windows network configuration. An omitted list intentionally
// falls back to Cloudflare so older clients keep working after a service
// update. A supplied but malformed list is rejected instead of silently
// changing the user's selection.
func NormalizeServers(servers []string) ([]string, error) {
	if len(servers) == 0 {
		return append([]string(nil), cloudflareFallback[:]...), nil
	}
	if len(servers) > MaxServers {
		return nil, fmt.Errorf("at most %d DNS servers are allowed", MaxServers)
	}

	normalized := make([]string, 0, len(servers))
	seen := make(map[string]struct{}, len(servers))
	for i, raw := range servers {
		if raw == "" || strings.TrimSpace(raw) != raw {
			return nil, fmt.Errorf("DNS server %d is not a canonical IPv4 address", i+1)
		}

		addr, err := netip.ParseAddr(raw)
		if err != nil || !addr.Is4() || addr.String() != raw || !addr.IsGlobalUnicast() {
			return nil, fmt.Errorf("DNS server %d is not a routable canonical IPv4 address", i+1)
		}
		if _, ok := seen[raw]; ok {
			continue
		}
		seen[raw] = struct{}{}
		normalized = append(normalized, raw)
	}

	return normalized, nil
}
