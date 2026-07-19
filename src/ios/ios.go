package ios

import (
	"context"
	"fmt"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"

	"segment/proxycoreproto"
	"segment/server"
)

var (
	lastCPUTime time.Duration
	lastCheck   time.Time
	cpuMutex    sync.Mutex
)

func StartGRPCIOS() bool {
	// Kept as a fail-closed compatibility symbol. Apple clients communicate
	// with the Packet Tunnel through provider messages, so exposing a second
	// loopback control plane would only add attack surface.
	return false
}

func StartCoreIOS(coreName string, dir string, config string, memory int32, isString bool, proxyPort int32) string {
	ctx := context.Background()

	req := &proxycoreproto.StartCoreRequest{
		CoreName:  coreName,
		Dir:       dir,
		Config:    config,
		Memory:    memory,
		IsString:  isString,
		ProxyPort: proxyPort,
		IsVpnMode: false,
	}

	_, err := server.HandleStartCore(ctx, req)
	if err != nil {
		return "ERROR_CORE: " + err.Error()
	}
	return "true"
}

func StopCoreIOS() bool {
	ctx := context.Background()
	_, err := server.HandleStopCore(ctx, &proxycoreproto.Empty{})
	return err == nil
}

func IsCoreRunningIOS() bool {
	ctx := context.Background()
	resp, err := server.HandleIsCoreRunning(ctx, &proxycoreproto.Empty{})
	if err != nil {
		return false
	}
	return resp.Message
}

func GetVersionIOS() string {
	ctx := context.Background()
	resp, err := server.HandleGetVersion(ctx, &proxycoreproto.Empty{})
	if err != nil {
		return "unknown"
	}
	return resp.Message
}

func MeasurePingIOS(urls string) string {
	// Apple app messages cannot cancel an in-flight gomobile call. Bound the
	// native operation so a timed-out candidate cannot hold the core mutex and
	// delay the next fallback transport indefinitely.
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	urlList := []string{}
	for _, u := range strings.Split(urls, ",") {
		u = strings.TrimSpace(u)
		if u != "" {
			urlList = append(urlList, u)
		}
	}

	req := &proxycoreproto.MeasurePingRequest{Url: urlList}
	resp, err := server.HandleMeasurePing(ctx, req)
	if err != nil {
		return err.Error()
	}

	delays := []string{}
	for _, r := range resp.Results {
		delays = append(delays, fmt.Sprintf("%d", r.Delay))
	}
	return strings.Join(delays, ",")
}

func FetchLogsIOS() string {
	ctx := context.Background()
	resp, err := server.HandleFetchLogs(ctx, &proxycoreproto.Empty{})
	if err != nil {
		return ""
	}
	return resp.Logs
}

func ClearLogsIOS() {
	ctx := context.Background()
	_, _ = server.HandleClearLogs(ctx, &proxycoreproto.Empty{})
}

func GetMemoryUsageIOS() string {
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	return fmt.Sprintf("%d", m.Alloc)
}

func GetCpuUsageIOS() string {
	cpuMutex.Lock()
	defer cpuMutex.Unlock()

	var rusage syscall.Rusage
	if err := syscall.Getrusage(syscall.RUSAGE_SELF, &rusage); err != nil {
		return "-1"
	}

	userTime := time.Duration(rusage.Utime.Sec)*time.Second + time.Duration(rusage.Utime.Usec)*time.Microsecond
	sysTime := time.Duration(rusage.Stime.Sec)*time.Second + time.Duration(rusage.Stime.Usec)*time.Microsecond
	totalCPUTime := userTime + sysTime

	now := time.Now()

	if lastCheck.IsZero() {
		lastCPUTime = totalCPUTime
		lastCheck = now
		return "0"
	}

	cpuDelta := totalCPUTime - lastCPUTime
	timeDelta := now.Sub(lastCheck)

	lastCPUTime = totalCPUTime
	lastCheck = now

	if timeDelta == 0 {
		return "0"
	}
	numCPU := runtime.NumCPU()
	if numCPU == 0 {
		numCPU = 1
	}

	percentage := (cpuDelta.Nanoseconds() * 100) / timeDelta.Nanoseconds()

	if percentage < 0 {
		return "0"
	}
	if percentage > 100*int64(numCPU) {
		return "100"
	}

	return fmt.Sprintf("%d", percentage)
}
