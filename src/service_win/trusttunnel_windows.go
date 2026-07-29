//go:build windows

package service_win

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const trustTunnelExecutableSHA256 = "149cfa2d45067e8a1984d24cbfc2e4de92e134f353262db6c033adcc5af64a34"
const trustTunnelWintunSHA256 = "e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce"
const maxTrustTunnelConfigurationBytes = 1536 * 1024

type StartTrustTunnelParams struct {
	Configuration string `json:"configuration"`
}

var trustTunnelProcess = struct {
	sync.Mutex
	cmd  *exec.Cmd
	done chan struct{}
}{}

func trustTunnelRunning() bool {
	trustTunnelProcess.Lock()
	defer trustTunnelProcess.Unlock()
	return trustTunnelProcess.cmd != nil && processStillRunningLocked()
}

func startTrustTunnel(configuration string) error {
	trustTunnelProcess.Lock()
	defer trustTunnelProcess.Unlock()
	configuration = strings.TrimSpace(configuration)
	if configuration == "" || len(configuration) > maxTrustTunnelConfigurationBytes {
		return errors.New("TrustTunnel configuration size is invalid")
	}
	if err := stopTrustTunnelLocked(); err != nil {
		return err
	}
	executable, err := verifiedTrustTunnelExecutable()
	if err != nil {
		return err
	}
	configurationPath, err := writeProtectedTrustTunnelConfig(configuration)
	if err != nil {
		return err
	}
	cmd := exec.Command(executable, "--config", configurationPath)
	cmd.Dir = filepath.Dir(executable)
	cmd.Stdout = nil
	cmd.Stderr = nil
	if err := cmd.Start(); err != nil {
		return errors.New("TrustTunnel process could not start")
	}
	done := make(chan struct{})
	trustTunnelProcess.cmd = cmd
	trustTunnelProcess.done = done
	go func() { _ = cmd.Wait(); close(done) }()
	time.Sleep(400 * time.Millisecond)
	if !processStillRunningLocked() {
		trustTunnelProcess.cmd = nil
		trustTunnelProcess.done = nil
		return errors.New("TrustTunnel process exited during startup")
	}
	return nil
}

func stopTrustTunnel() error {
	trustTunnelProcess.Lock()
	defer trustTunnelProcess.Unlock()
	return stopTrustTunnelLocked()
}

func stopTrustTunnelLocked() error {
	if trustTunnelProcess.cmd == nil {
		return nil
	}
	cmd := trustTunnelProcess.cmd
	done := trustTunnelProcess.done
	trustTunnelProcess.cmd = nil
	trustTunnelProcess.done = nil
	if cmd.Process == nil {
		return nil
	}
	_ = cmd.Process.Kill()
	select {
	case <-done:
		return nil
	case <-time.After(5 * time.Second):
		return errors.New("TrustTunnel process did not stop")
	}
}

func processStillRunningLocked() bool {
	if trustTunnelProcess.done == nil {
		return false
	}
	select {
	case <-trustTunnelProcess.done:
		return false
	default:
		return true
	}
}

func verifiedTrustTunnelExecutable() (string, error) {
	serviceExecutable, err := os.Executable()
	if err != nil {
		return "", errors.New("Guardex service path is unavailable")
	}
	sourceDirectory := filepath.Join(filepath.Dir(serviceExecutable), "trusttunnel")
	executable, err := readVerifiedFile(filepath.Join(sourceDirectory, "trusttunnel_client.exe"), trustTunnelExecutableSHA256)
	if err != nil {
		return "", errors.New("TrustTunnel runtime is not installed")
	}
	wintun, err := readVerifiedFile(filepath.Join(sourceDirectory, "wintun.dll"), trustTunnelWintunSHA256)
	if err != nil {
		return "", errors.New("TrustTunnel Wintun runtime integrity check failed")
	}
	directory, err := protectedTrustTunnelDirectory()
	if err != nil {
		return "", err
	}
	path := filepath.Join(directory, "trusttunnel_client.exe")
	if err := writeAtomicFile(path, executable, 0700); err != nil {
		return "", errors.New("TrustTunnel protected runtime could not be staged")
	}
	if err := writeAtomicFile(filepath.Join(directory, "wintun.dll"), wintun, 0600); err != nil {
		return "", errors.New("TrustTunnel protected Wintun runtime could not be staged")
	}
	return path, nil
}

func writeProtectedTrustTunnelConfig(configuration string) (string, error) {
	directory, err := protectedTrustTunnelDirectory()
	if err != nil {
		return "", err
	}
	path := filepath.Join(directory, "client.toml")
	if err := writeAtomicFile(path, []byte(configuration+"\n"), 0600); err != nil {
		return "", errors.New("TrustTunnel configuration could not be activated")
	}
	return path, nil
}

func protectedTrustTunnelDirectory() (string, error) {
	programData := strings.TrimSpace(os.Getenv("ProgramData"))
	if programData == "" {
		programData = `C:\ProgramData`
	}
	directory := filepath.Join(programData, "Guardex", "TrustTunnel")
	if err := os.MkdirAll(directory, 0700); err != nil {
		return "", errors.New("TrustTunnel configuration directory could not be created")
	}
	// Remove inherited access and allow only SYSTEM and local Administrators.
	acl := exec.Command("icacls.exe", directory, "/inheritance:r", "/grant:r", "*S-1-5-18:(OI)(CI)F", "*S-1-5-32-544:(OI)(CI)F")
	if output, err := acl.CombinedOutput(); err != nil {
		return "", fmt.Errorf("TrustTunnel configuration ACL failed: %s", safeWindowsError(output))
	}
	return directory, nil
}

func readVerifiedFile(path, expectedSHA256 string) ([]byte, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	digest := sha256.Sum256(raw)
	if hex.EncodeToString(digest[:]) != expectedSHA256 {
		return nil, errors.New("integrity check failed")
	}
	return raw, nil
}

func writeAtomicFile(path string, content []byte, mode os.FileMode) error {
	directory := filepath.Dir(path)
	temporary, err := os.CreateTemp(directory, ".client-*.toml")
	if err != nil {
		return errors.New("protected temporary file could not be created")
	}
	temporaryPath := temporary.Name()
	defer os.Remove(temporaryPath)
	if err := temporary.Chmod(mode); err != nil {
		temporary.Close()
		return errors.New("protected file permissions failed")
	}
	if _, err := temporary.Write(content); err != nil {
		temporary.Close()
		return errors.New("protected file could not be written")
	}
	if err := temporary.Sync(); err != nil {
		temporary.Close()
		return errors.New("protected file could not be synchronized")
	}
	if err := temporary.Close(); err != nil {
		return errors.New("protected file could not be closed")
	}
	_ = os.Remove(path)
	if err := os.Rename(temporaryPath, path); err != nil {
		return errors.New("protected file could not be activated")
	}
	return nil
}

func safeWindowsError(output []byte) string {
	value := strings.TrimSpace(string(output))
	if value == "" {
		return "command failed"
	}
	if len(value) > 160 {
		value = value[:160]
	}
	return value
}
