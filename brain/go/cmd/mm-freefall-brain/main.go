// Command mm-freefall-brain is the local brain of Mm Freefall: it
// plans small computer tasks from voice or text, gates every step for
// safety, and (only in background/drive mode) executes them.
//
// Subcommands:
//
//	serve    run the localhost HTTP API (default)
//	doctor   print configuration and permission hints in plain words
//	demo     offline dry-run plan for --text, no model, no network
//	version  print the version
//
// API keys come from the environment only (MM_FREEFALL_API_KEY,
// OPENAI_API_KEY, OPENROUTER_API_KEY). There is deliberately no flag
// for a key, so one can never land in shell history or a process list.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"strings"

	"mmfreefall/brain/internal/brain"
)

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "mm-freefall-brain:", err)
		os.Exit(1)
	}
}

func run(args []string) error {
	command := "serve"
	if len(args) > 0 && !strings.HasPrefix(args[0], "-") {
		command = args[0]
		args = args[1:]
	}

	fs := flag.NewFlagSet("mm-freefall-brain "+command, flag.ContinueOnError)
	addr := fs.String("addr", brain.DefaultAddr, "address to listen on (serve)")
	provider := fs.String("provider", string(brain.ProviderDemo),
		"planner provider: demo, openai-compatible, or ollama")
	model := fs.String("model", "", "planner model name (default depends on provider)")
	baseURL := fs.String("base-url", "", "planner base URL (default depends on provider)")
	text := fs.String("text", "", "request text (demo)")
	if err := fs.Parse(args); err != nil {
		return err
	}

	cfg, err := brain.ResolveConfig(brain.Config{
		Addr:     *addr,
		Provider: brain.Provider(*provider),
		Model:    *model,
		BaseURL:  *baseURL,
	}, nil)
	if err != nil {
		return err
	}

	switch command {
	case "version":
		fmt.Println("mm-freefall-brain", brain.Version)
		return nil
	case "doctor":
		printDoctor(brain.Doctor(cfg, brain.NewExecutor()))
		return nil
	case "demo":
		return runDemo(*text)
	case "serve":
		server := brain.NewServer(cfg)
		server.Logger = log.New(os.Stderr, "", log.LstdFlags)
		fmt.Printf("mm-freefall-brain %s listening on http://%s (provider %s)\n",
			brain.Version, cfg.Addr, cfg.Provider)
		fmt.Println("dry-run is the default mode; nothing executes unless a request asks for background/drive")
		return server.ListenAndServe()
	default:
		return fmt.Errorf("unknown command %q (want serve, doctor, demo, or version)", command)
	}
}

// runDemo plans offline: instant commands when they match, otherwise
// the scripted demo planner. It prints the plan as JSON and never
// executes anything.
func runDemo(text string) error {
	text = strings.TrimSpace(text)
	if text == "" {
		return fmt.Errorf(`demo needs --text, for example: demo --text "scroll down"`)
	}
	plan, instant := brain.ParseInstant(text, nil)
	if !instant {
		plan = brain.DemoPlan(text)
	}
	out, err := json.MarshalIndent(plan, "", "  ")
	if err != nil {
		return err
	}
	fmt.Println(string(out))
	fmt.Println("demo only: nothing was executed")
	return nil
}

func printDoctor(report brain.DoctorReport) {
	fmt.Println("Mm Freefall brain doctor")
	fmt.Println("-----------------------")
	fmt.Println("Version:        ", report.Version)
	fmt.Println("Listen address: ", report.Addr)
	fmt.Println("Planner:        ", report.Provider)
	if report.Model != "" {
		fmt.Println("Model:          ", report.Model)
	}
	if report.BaseURL != "" {
		fmt.Println("Planner URL:    ", report.BaseURL)
	}
	if report.KeyPresent {
		fmt.Println("API key:         present (from environment, value never shown)")
	} else {
		fmt.Println("API key:         not set (demo and ollama do not need one)")
	}
	if len(report.KeyEnvNames) > 0 {
		fmt.Println("Key variables set:", strings.Join(report.KeyEnvNames, ", "))
	} else {
		fmt.Println("Key variables set: none of MM_FREEFALL_API_KEY, OPENAI_API_KEY, OPENROUTER_API_KEY")
	}
	fmt.Println("Executor:       ", report.Executor)
	if report.ScreenCapture {
		fmt.Println("Screen capture:  available (POST /v1/screen, consent required per capture)")
	} else {
		fmt.Println("Screen capture:  not available on this platform")
	}
	fmt.Println(" ", report.ScreenHint)
	if report.WhisperReachable {
		fmt.Println("Whisper local:   listening at", report.WhisperURL)
	} else {
		fmt.Println("Whisper local:   not reachable at", report.WhisperURL)
	}
	fmt.Println(" ", report.WhisperHint)
	fmt.Println()
	fmt.Println("Good to know:")
	for _, hint := range report.Hints {
		fmt.Println(" -", hint)
	}
}
