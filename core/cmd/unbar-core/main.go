// Command unbar-core is the macOS helper behind Unbar.app: a thin main
// around the core's ControlServer (core/control.go).
//
// The app spawns it, writes ONE JSON line to stdin and keeps the pipe open:
//
//	{"token":"..."}
//
// The token is the random per-run control secret (never on the command
// line, where `ps` would show it). The helper prints exactly one stdout line,
//
//	READY control=127.0.0.1:PORT
//
// and logs to stderr. When stdin reaches EOF the app is gone (quit, crash or
// kill), so the helper stops the tunnel and exits: no orphan, no PID polling.
package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"

	"github.com/viahamed/unbar-dashboard/core"
)

func fatalf(format string, args ...any) {
	fmt.Fprintf(os.Stderr, "unbar-core: "+format+"\n", args...)
	os.Exit(1)
}

// readToken reads the config line. It fails closed: no token, no start.
func readToken(r *bufio.Reader) (string, error) {
	line, err := r.ReadBytes('\n')
	if err != nil {
		return "", fmt.Errorf("cannot read stdin config: %w", err)
	}
	var cfg struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(line, &cfg); err != nil {
		return "", fmt.Errorf("bad stdin config: %w", err)
	}
	if len(cfg.Token) < 32 {
		return "", fmt.Errorf("stdin config token is missing or too short")
	}
	return cfg.Token, nil
}

func main() {
	log.SetOutput(os.Stderr)
	log.SetFlags(log.LstdFlags)

	stdin := bufio.NewReader(os.Stdin)
	token, err := readToken(stdin)
	if err != nil {
		fatalf("%v", err)
	}

	srv := core.NewControlServer(token)
	if dir, err := os.UserConfigDir(); err == nil { // ~/Library/Application Support
		dir = filepath.Join(dir, "Unbar")
		if err := os.MkdirAll(dir, 0o700); err == nil {
			srv.SetGeoDir(filepath.Join(dir, "geo"))
			if msg := core.SetCrashFile(filepath.Join(dir, "core-crash.log")); msg != "" {
				log.Printf("unbar-core: crash file not set: %s", msg)
			}
		}
	}

	addr, err := srv.Start("127.0.0.1:0")
	if err != nil {
		fatalf("cannot start control server: %v", err)
	}
	fmt.Printf("READY control=%s\n", addr)

	parentGone := make(chan struct{})
	go func() {
		_, _ = io.Copy(io.Discard, stdin)
		close(parentGone)
	}()
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGINT, syscall.SIGTERM)
	select {
	case <-srv.Done():
	case <-parentGone:
	case <-sig:
	}
	srv.Disconnect()
}
