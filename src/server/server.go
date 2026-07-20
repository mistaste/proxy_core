package server

import (
	"context"
	"crypto/subtle"
	"fmt"
	"log/slog"
	"net"
	"os"
	"strings"
	"sync"
	"time"

	"segment/global"
	"segment/liboutline"
	"segment/libtun"
	"segment/libxray"
	"segment/proxycoreproto"
	"segment/slogger"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
)

var (
	isVpnMode       bool
	wg              sync.WaitGroup
	isServerStarted bool
	serverPort      int
	serverAuthToken string
	serverLock      sync.Mutex

	coreRegistry   = make(map[string]Core)
	coreLock       sync.RWMutex
	activeCoreName = libxray.GetXrayService().CoreName()
)

type Core interface {
	Start(ctx context.Context, opts global.StartOptions) error
	Stop(ctx context.Context) error
	IsRunning() bool
	Version() string
	MeasurePing(ctx context.Context, urls []string) (*proxycoreproto.MeasurePingResponse, error)
	FetchLogs() string
	ClearLogs() bool
	CoreName() string
	GetTrafficStats() (uplink int64, downlink int64)
}

func init() {
	registerCore(libxray.GetXrayService())
	registerCore(liboutline.GetOutlineService())
}

func registerCore(c Core) {
	coreLock.Lock()
	defer coreLock.Unlock()
	coreRegistry[c.CoreName()] = c
}

func getCore(name string) (Core, error) {
	coreLock.RLock()
	core, ok := coreRegistry[name]
	coreLock.RUnlock()
	if !ok {
		return nil, fmt.Errorf("core '%s' not registered", name)
	}
	return core, nil
}

func getActiveCore() (Core, error) {
	return getCore(activeCoreName)
}

type server struct {
	proxycoreproto.UnimplementedProxyCoreServer
	logger *slog.Logger
}

func (s *server) StartCore(ctx context.Context, req *proxycoreproto.StartCoreRequest) (*proxycoreproto.Empty, error) {

	core, err := getCore(req.CoreName)
	if err != nil {
		return nil, err
	}

	coreLock.Lock()
	activeCoreName = req.CoreName
	coreLock.Unlock()

	isVpnMode = req.IsVpnMode

	opts := global.StartOptions{
		Dir:       req.Dir,
		Config:    req.Config,
		Memory:    int64(req.Memory),
		IsString:  req.IsString,
		ProxyPort: req.ProxyPort,
	}

	if err := core.Start(ctx, opts); err != nil {
		return nil, fmt.Errorf("failed to start core '%s': %w", req.CoreName, err)
	}
	s.logger.Info("Core started")

	if isVpnMode && !libtun.IsStarted() {
		if err := libtun.Start(int(req.TunFD), fmt.Sprintf("127.0.0.1:%d", req.ProxyPort)); err != nil {
			return nil, fmt.Errorf("failed to start tun2socks: %w", err)
		}
		s.logger.Info("Tun2socks started")
	}

	return &proxycoreproto.Empty{}, nil
}

func (s *server) StopCore(ctx context.Context, _ *proxycoreproto.Empty) (*proxycoreproto.Empty, error) {
	core, err := getActiveCore()
	if err != nil {
		return nil, err
	}

	if !core.IsRunning() {
		return &proxycoreproto.Empty{}, nil
	}

	if err := core.Stop(ctx); err != nil {
		return nil, fmt.Errorf("failed to stop core: %w", err)
	}
	s.logger.Info("Core stopped")

	if libtun.IsStarted() {
		libtun.Stop()
		s.logger.Info("Tun2socks stopped")
	}

	return &proxycoreproto.Empty{}, nil
}

func (s *server) IsCoreRunning(ctx context.Context, _ *proxycoreproto.Empty) (*proxycoreproto.BooleanResponse, error) {
	core, err := getActiveCore()
	if err != nil {
		return nil, err
	}
	return &proxycoreproto.BooleanResponse{Message: core.IsRunning()}, nil
}

func (s *server) GetVersion(ctx context.Context, _ *proxycoreproto.Empty) (*proxycoreproto.VersionResponse, error) {
	core, err := getActiveCore()
	if err != nil {
		return nil, err
	}
	return &proxycoreproto.VersionResponse{Message: core.Version()}, nil
}

func (s *server) MeasurePing(ctx context.Context, req *proxycoreproto.MeasurePingRequest) (*proxycoreproto.MeasurePingResponse, error) {
	core, err := getActiveCore()
	if err != nil {
		return nil, err
	}

	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()

	return core.MeasurePing(ctx, req.Url)
}

func (s *server) FetchLogs(ctx context.Context, _ *proxycoreproto.Empty) (*proxycoreproto.LogResponse, error) {
	core, err := getActiveCore()
	if err != nil {
		return nil, err
	}
	if !core.IsRunning() {
		return nil, fmt.Errorf("core is not running")
	}
	return &proxycoreproto.LogResponse{Logs: core.FetchLogs()}, nil
}

func (s *server) ClearLogs(ctx context.Context, _ *proxycoreproto.Empty) (*proxycoreproto.Empty, error) {
	core, err := getActiveCore()
	if err != nil {
		return nil, err
	}
	if !core.IsRunning() {
		return nil, fmt.Errorf("core is not running")
	}
	if !core.ClearLogs() {
		return nil, fmt.Errorf("failed to clear logs")
	}
	return &proxycoreproto.Empty{}, nil
}

func (s *server) GetTrafficStats(ctx context.Context, _ *proxycoreproto.Empty) (*proxycoreproto.TrafficStatsResponse, error) {
	core, err := getActiveCore()
	if err != nil {
		return nil, err
	}
	uplink, downlink := core.GetTrafficStats()
	return &proxycoreproto.TrafficStatsResponse{
		UplinkTotal:   uplink,
		DownlinkTotal: downlink,
	}, nil
}

func HandleStartCore(ctx context.Context, req *proxycoreproto.StartCoreRequest) (*proxycoreproto.Empty, error) {
	l := slog.New(slogger.NewMultiplatformConsoleHandler(os.Stdout, &slogger.Options{
		Level: slog.LevelDebug,
	}))
	return (&server{logger: l}).StartCore(ctx, req)
}
func HandleStopCore(ctx context.Context, req *proxycoreproto.Empty) (*proxycoreproto.Empty, error) {
	l := slog.New(slogger.NewMultiplatformConsoleHandler(os.Stdout, &slogger.Options{
		Level: slog.LevelDebug,
	}))
	return (&server{logger: l}).StopCore(ctx, req)
}
func HandleIsCoreRunning(ctx context.Context, req *proxycoreproto.Empty) (*proxycoreproto.BooleanResponse, error) {
	return (&server{}).IsCoreRunning(ctx, req)
}
func HandleGetVersion(ctx context.Context, req *proxycoreproto.Empty) (*proxycoreproto.VersionResponse, error) {
	return (&server{}).GetVersion(ctx, req)
}
func HandleMeasurePing(ctx context.Context, req *proxycoreproto.MeasurePingRequest) (*proxycoreproto.MeasurePingResponse, error) {
	return (&server{}).MeasurePing(ctx, req)
}
func HandleFetchLogs(ctx context.Context, req *proxycoreproto.Empty) (*proxycoreproto.LogResponse, error) {
	return (&server{}).FetchLogs(ctx, req)
}
func HandleClearLogs(ctx context.Context, req *proxycoreproto.Empty) (*proxycoreproto.Empty, error) {
	return (&server{}).ClearLogs(ctx, req)
}
func HandleGetTrafficStats(ctx context.Context, req *proxycoreproto.Empty) (*proxycoreproto.TrafficStatsResponse, error) {
	return (&server{}).GetTrafficStats(ctx, req)
}

func waitForServer() {
	wg.Wait()
}

func WaitForServer() {
	waitForServer()
}

const (
	minimumGRPCAuthTokenLength = 32
	maximumGRPCAuthTokenLength = 256
)

func validateGRPCAuthToken(token string) error {
	if len(token) < minimumGRPCAuthTokenLength || len(token) > maximumGRPCAuthTokenLength {
		return fmt.Errorf("gRPC authentication token must contain between %d and %d bytes", minimumGRPCAuthTokenLength, maximumGRPCAuthTokenLength)
	}
	if strings.TrimSpace(token) != token {
		return fmt.Errorf("gRPC authentication token must not contain surrounding whitespace")
	}
	return nil
}

func grpcAuthUnaryInterceptor(authToken string) grpc.UnaryServerInterceptor {
	expected := []byte("Bearer " + authToken)
	return func(
		ctx context.Context,
		req any,
		info *grpc.UnaryServerInfo,
		handler grpc.UnaryHandler,
	) (any, error) {
		md, ok := metadata.FromIncomingContext(ctx)
		if !ok {
			return nil, status.Error(codes.Unauthenticated, "local RPC authentication is required")
		}
		for _, candidate := range md.Get("authorization") {
			if subtle.ConstantTimeCompare([]byte(candidate), expected) == 1 {
				return handler(ctx, req)
			}
		}
		return nil, status.Error(codes.Unauthenticated, "invalid local RPC credentials")
	}
}

func startGRPCServer(l *slog.Logger, authToken string) (int, error) {
	if err := validateGRPCAuthToken(authToken); err != nil {
		return 0, err
	}

	serverLock.Lock()
	defer serverLock.Unlock()

	if isServerStarted {
		if subtle.ConstantTimeCompare([]byte(authToken), []byte(serverAuthToken)) != 1 {
			return 0, fmt.Errorf("gRPC server is already initialized with different credentials")
		}
		return serverPort, nil
	}

	// Bind synchronously before reporting success. Using an ephemeral IPv4
	// loopback port prevents another local process from pre-binding a known
	// endpoint and impersonating the native core.
	lis, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return 0, fmt.Errorf("listen on local RPC endpoint: %w", err)
	}

	tcpAddress, ok := lis.Addr().(*net.TCPAddr)
	if !ok || tcpAddress.Port <= 0 {
		_ = lis.Close()
		return 0, fmt.Errorf("local RPC listener returned an invalid address")
	}

	grpcServer := grpc.NewServer(grpc.UnaryInterceptor(grpcAuthUnaryInterceptor(authToken)))
	proxycoreproto.RegisterProxyCoreServer(grpcServer, &server{logger: l})

	isServerStarted = true
	serverPort = tcpAddress.Port
	serverAuthToken = authToken

	wg.Add(1)
	go func(port int) {
		defer wg.Done()
		l.Info("gRPC server listening on authenticated loopback endpoint", slog.Int("port", port))
		serveErr := grpcServer.Serve(lis)

		serverLock.Lock()
		isServerStarted = false
		serverPort = 0
		serverAuthToken = ""
		serverLock.Unlock()

		if serveErr != nil {
			l.Error("gRPC serve failed", slog.Any("error", serveErr))
		}
	}(serverPort)

	return serverPort, nil
}

func StartGRPCServer(authToken string) int {
	l := slog.New(slogger.NewMultiplatformConsoleHandler(os.Stdout, &slogger.Options{
		Level: slog.LevelDebug,
	}))

	l.Info("Starting authenticated gRPC server")
	port, err := startGRPCServer(l, authToken)
	if err != nil {
		l.Error("Failed to start gRPC server", slog.Any("error", err))
		return 0
	}
	return port
}
