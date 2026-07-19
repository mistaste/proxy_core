package server

import (
	"context"
	"fmt"
	"io"
	"log/slog"
	"net"
	"strings"
	"testing"
	"time"

	"segment/proxycoreproto"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/credentials/insecure"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
)

func TestValidateGRPCAuthToken(t *testing.T) {
	t.Parallel()

	valid := strings.Repeat("a", minimumGRPCAuthTokenLength)
	if err := validateGRPCAuthToken(valid); err != nil {
		t.Fatalf("valid token rejected: %v", err)
	}

	for _, token := range []string{
		"too-short",
		" " + valid,
		valid + "\n",
		strings.Repeat("a", maximumGRPCAuthTokenLength+1),
	} {
		if err := validateGRPCAuthToken(token); err == nil {
			t.Fatalf("invalid token accepted: %q", token)
		}
	}
}

func TestGRPCAuthUnaryInterceptor(t *testing.T) {
	t.Parallel()

	token := strings.Repeat("b", minimumGRPCAuthTokenLength)
	interceptor := grpcAuthUnaryInterceptor(token)
	called := false
	handler := func(context.Context, any) (any, error) {
		called = true
		return "ok", nil
	}

	ctx := metadata.NewIncomingContext(
		context.Background(),
		metadata.Pairs("authorization", "Bearer "+token),
	)
	response, err := interceptor(ctx, nil, &grpc.UnaryServerInfo{}, handler)
	if err != nil {
		t.Fatalf("authenticated request rejected: %v", err)
	}
	if !called || response != "ok" {
		t.Fatalf("handler was not invoked successfully: called=%v response=%v", called, response)
	}

	for name, unauthorizedContext := range map[string]context.Context{
		"missing": context.Background(),
		"wrong": metadata.NewIncomingContext(
			context.Background(),
			metadata.Pairs("authorization", "Bearer "+strings.Repeat("c", minimumGRPCAuthTokenLength)),
		),
	} {
		t.Run(name, func(t *testing.T) {
			called = false
			_, err := interceptor(unauthorizedContext, nil, &grpc.UnaryServerInfo{}, handler)
			if status.Code(err) != codes.Unauthenticated {
				t.Fatalf("unexpected status: %v", err)
			}
			if called {
				t.Fatal("unauthenticated request reached the handler")
			}
		})
	}
}

func TestStartGRPCServerBindsSynchronouslyAndRequiresAuth(t *testing.T) {
	token := strings.Repeat("d", minimumGRPCAuthTokenLength)
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	port, err := startGRPCServer(logger, token)
	if err != nil {
		t.Fatalf("start gRPC server: %v", err)
	}
	if port < 1 || port > 65535 {
		t.Fatalf("invalid ephemeral port: %d", port)
	}

	// The listener must already be bound when startGRPCServer returns. This
	// guards against the old pre-bind race where initialization reported success
	// before the fixed endpoint had actually been claimed.
	listener, listenErr := net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", port))
	if listenErr == nil {
		_ = listener.Close()
		t.Fatal("RPC endpoint was not bound synchronously")
	}

	conn, err := grpc.NewClient(
		fmt.Sprintf("127.0.0.1:%d", port),
		grpc.WithTransportCredentials(insecure.NewCredentials()),
	)
	if err != nil {
		t.Fatalf("create gRPC client: %v", err)
	}
	defer conn.Close()
	client := proxycoreproto.NewProxyCoreClient(conn)

	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	if _, err := client.GetVersion(ctx, &proxycoreproto.Empty{}); status.Code(err) != codes.Unauthenticated {
		t.Fatalf("unauthenticated request returned %v", err)
	}

	authenticatedContext := metadata.NewOutgoingContext(
		ctx,
		metadata.Pairs("authorization", "Bearer "+token),
	)
	if _, err := client.GetVersion(authenticatedContext, &proxycoreproto.Empty{}); err != nil {
		t.Fatalf("authenticated request failed: %v", err)
	}
}
