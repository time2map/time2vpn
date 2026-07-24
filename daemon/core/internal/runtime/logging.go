package runtime

import (
	"fmt"
	"io"
	"log/slog"
	"os"
	"sync"
)

var (
	logMu   sync.Mutex
	logPath string
	logFile *os.File
)

// SetLogPath redirects slog (and is used as sing-box log output) to path.
// Safe to call before Start; replaces any previous file.
func SetLogPath(path string) error {
	logMu.Lock()
	defer logMu.Unlock()

	if path == "" {
		if logFile != nil {
			_ = logFile.Close()
			logFile = nil
		}
		logPath = ""
		slog.SetDefault(slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelInfo})))
		return nil
	}

	f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
	if err != nil {
		return fmt.Errorf("open log path: %w", err)
	}
	if logFile != nil {
		_ = logFile.Close()
	}
	logFile = f
	logPath = path

	// Mirror to stderr (Console.app) and the App Group tunnel.log.
	w := io.MultiWriter(os.Stderr, f)
	slog.SetDefault(slog.New(slog.NewTextHandler(w, &slog.HandlerOptions{Level: slog.LevelInfo})))
	return nil
}

// LogOutputPath returns the configured file path for sing-box log.Output, or "stderr".
func LogOutputPath() string {
	logMu.Lock()
	defer logMu.Unlock()
	if logPath != "" {
		return logPath
	}
	return "stderr"
}
