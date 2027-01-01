// Command mm-freefall-brain is the local brain of Mm Freefall: it
// plans small computer tasks from voice or text, gates every step for
// safety, and (only in background/drive mode) executes them.
//
// Subcommands:
//
//	serve    run the localhost HTTP API (default)
//	mcp      run the MCP tool server on stdio (stdout is protocol only)
//	doctor   print configuration and permission hints in plain words
//	demo     offline dry-run plan for --text, no model, no network
//	bench    offline demo run, printed as a timing table
//	pack     community packs: pack list | pack validate <file> | pack show <name>
//	update-check  ask GitHub for the latest release and compare versions (downloads nothing)
//	version  print the version
//
// API keys come from the environment only (MM_FREEFALL_API_KEY,
// OPENAI_API_KEY, OPENROUTER_API_KEY). There is deliberately no flag
// for a key, so one can never land in shell history or a process list.
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"runtime"
	"strings"
	"time"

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

	if command == "pack" {
		return runPack(args)
	}

	fs := flag.NewFlagSet("mm-freefall-brain "+command, flag.ContinueOnError)
	addr := fs.String("addr", brain.DefaultAddr, "address to listen on (serve)")
	provider := fs.String("provider", string(brain.ProviderDemo),
		"planner provider: demo, openai-compatible, or ollama")
	model := fs.String("model", "", "planner model name (default depends on provider)")
	baseURL := fs.String("base-url", "", "planner base URL (default depends on provider)")
	text := fs.String("text", "", "request text (demo, bench)")
	registry := fs.String("registry", "", "pack registry directory (serve; default ./registry or MM_FREEFALL_REGISTRY)")
	current := fs.String("current", brain.Version, "current version to compare (update-check)")
	platform := fs.String("platform", runtime.GOOS, "platform whose release asset to name (update-check): android, windows, macos, linux, ios")
	apiURL := fs.String("api-url", brain.DefaultUpdateAPIURL, "latest-release API URL (update-check; https, or http on loopback)")
	asJSON := fs.Bool("json", false, "print the report as JSON (update-check)")
	if err := fs.Parse(args); err != nil {
		return err
	}

	cfg, err := brain.ResolveConfig(brain.Config{
		Addr:        *addr,
		Provider:    brain.Provider(*provider),
		Model:       *model,
		BaseURL:     *baseURL,
		RegistryDir: *registry,
	}, nil)
	if err != nil {
		return err
	}

	switch command {
	case "version":
		fmt.Println("mm-freefall-brain", brain.Version)
		return nil
	case "update-check":
		return runUpdateCheck(*apiURL, *current, *platform, *asJSON)
	case "doctor":
		printDoctor(brain.Doctor(cfg, brain.NewExecutor()))
		return nil
	case "demo":
		return runDemo(*text)
	case "bench":
		return runBench(cfg, *text)
	case "mcp":
		// Stdout is the MCP protocol channel: nothing human may
		// be printed there. Logs (method/tool names only) go to
		// stderr.
		mcp := &brain.MCPServer{
			Server: brain.NewServer(cfg),
			Logger: log.New(os.Stderr, "", log.LstdFlags),
		}
		return mcp.Serve(os.Stdin, os.Stdout)
	case "serve":
		server := brain.NewServer(cfg)
		server.Logger = log.New(os.Stderr, "", log.LstdFlags)
		fmt.Printf("mm-freefall-brain %s listening on http://%s (provider %s)\n",
			brain.Version, cfg.Addr, cfg.Provider)
		fmt.Println("dry-run is the default mode; nothing executes unless a request asks for background/drive")
		return server.ListenAndServe()
	default:
		return fmt.Errorf("unknown command %q (want serve, mcp, doctor, demo, bench, pack, update-check, or version)", command)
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

// runBench performs the offline demo run (instant plan, demo plan,
// heuristic decision, dry-run execute) and prints its bench table.
// Nothing executes and no network is touched; the table carries
// timing metadata only, never request text.
func runBench(cfg brain.Config, text string) error {
	records, err := brain.RunBenchDemo(cfg, text)
	if err != nil {
		return err
	}
	fmt.Println("Mm Freefall brain bench (offline demo run, nothing executed)")
	brain.FormatBenchTable(os.Stdout, records)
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
	if report.LinuxToolsHint != "" {
		fmt.Println(" ", report.LinuxToolsHint)
	}
	if report.ScreenCapture {
		fmt.Println("Screen capture:  available (POST /v1/screen, consent required per capture)")
	} else {
		fmt.Println("Screen capture:  not available (see hint below)")
	}
	fmt.Println(" ", report.ScreenHint)
	switch report.WhisperStatus {
	case brain.WhisperStatusListening:
		fmt.Println("Whisper local:   listening at", report.WhisperURL, "(dial only; not proven to be whisper)")
	case brain.WhisperStatusInvalidURL:
		fmt.Println("Whisper local:   NOT usable — invalid/non-loopback URL", report.WhisperURL)
	default:
		fmt.Println("Whisper local:   not running at", report.WhisperURL, "(/v1/transcribe will answer 502)")
	}
	fmt.Println("Whisper audio:  ", report.WhisperExpectedFormat)
	fmt.Println(" ", report.WhisperHint)
	fmt.Println("Zepa bridge:    ", report.ZepaBridgeStatus, "(source:", report.ZepaBridgeSource+")")
	fmt.Println(" ", report.ZepaBridgeHint)
	fmt.Println()
	fmt.Println("v1.0 checklist:")
	for _, check := range report.Checklist {
		fmt.Printf(" [%s] %s — %s\n", check.Status, check.Label, check.Detail)
	}
	fmt.Println()
	fmt.Println("Good to know:")
	for _, hint := range report.Hints {
		fmt.Println(" -", hint)
	}
}

// runUpdateCheck is check-only: one metadata GET to the GitHub
// releases API, a version comparison, and the asset name for this
// platform. Nothing is downloaded or installed, and no key is sent.
func runUpdateCheck(apiURL, current, platform string, asJSON bool) error {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	report, err := brain.CheckForUpdate(ctx, nil, apiURL, current, platform)
	if err != nil {
		return err
	}
	if asJSON {
		out, err := json.MarshalIndent(report, "", "  ")
		if err != nil {
			return err
		}
		fmt.Println(string(out))
		return nil
	}
	fmt.Println("Mm Freefall update check (check only — nothing is downloaded)")
	fmt.Println("Current version:", report.Current)
	fmt.Println("Latest release: ", report.Latest)
	fmt.Println("Platform:       ", report.Platform)
	if report.UpdateAvailable {
		fmt.Println("Update:          available")
		if report.Asset != nil {
			fmt.Printf("Asset for %s: %s (%d bytes)\n  %s\n", report.Platform, report.Asset.Name, report.Asset.Size, report.Asset.URL)
		}
	} else {
		fmt.Println("Update:          none")
	}
	fmt.Println("Release page:   ", report.ReleaseURL)
	fmt.Println(report.Note)
	return nil
}

// runPack implements the community-pack CLI:
//
//	pack list [--registry DIR]        verified packs in the registry
//	pack validate <file>              check one pack file, line by line
//	pack show <name> [--registry DIR] print one verified pack
//
// Listing and showing go through LoadRegistry, so a pack whose file
// no longer matches its indexed SHA-256 is an error, never shown.
func runPack(args []string) error {
	if len(args) == 0 {
		return fmt.Errorf("pack needs a subcommand: pack list, pack validate <file>, or pack show <name>")
	}
	sub, rest := args[0], args[1:]
	registryDir, positional, err := extractRegistryFlag(rest)
	if err != nil {
		return err
	}
	switch sub {
	case "list":
		if len(positional) != 0 {
			return fmt.Errorf("pack list takes no arguments (use --registry DIR to point at a registry)")
		}
		dir := brain.FindRegistryDir(registryDir)
		if dir == "" {
			fmt.Println("no pack registry found (looked for ./registry; use --registry DIR or MM_FREEFALL_REGISTRY)")
			return nil
		}
		index, err := brain.LoadRegistry(dir)
		if err != nil {
			return err
		}
		fmt.Printf("pack registry %s (format %d, %d packs, all verified)\n", dir, index.Version, len(index.Packs))
		for _, entry := range index.Packs {
			fmt.Printf("  %-20s %-9s %-9s by %s — %s\n",
				entry.Name, entry.Version, entry.Kind, entry.Author, entry.DescriptionEN)
		}
		return nil
	case "validate":
		if len(positional) != 1 {
			return fmt.Errorf("pack validate needs exactly one file, for example: pack validate registry/packs/browser-basics.txt")
		}
		pack, err := brain.LoadPackFile(positional[0])
		if err != nil {
			return err
		}
		fmt.Printf("OK %s %s (%s) by %s: %d entries, all checks passed\n",
			pack.Name, pack.Version, pack.Kind, pack.Author, len(pack.Entries))
		return nil
	case "show":
		if len(positional) != 1 {
			return fmt.Errorf("pack show needs exactly one pack name, for example: pack show browser-basics")
		}
		dir := brain.FindRegistryDir(registryDir)
		if dir == "" {
			return fmt.Errorf("no pack registry found (looked for ./registry; use --registry DIR or MM_FREEFALL_REGISTRY)")
		}
		entry, pack, text, err := brain.RegistryPack(dir, positional[0])
		if err != nil {
			return err
		}
		fmt.Printf("%s %s (%s) by %s\n%s\n%s\nfile %s sha256 %s (verified, %d entries)\n\n%s",
			entry.Name, entry.Version, entry.Kind, entry.Author,
			entry.DescriptionEN, entry.DescriptionMM,
			entry.File, entry.SHA256, len(pack.Entries), text)
		if !strings.HasSuffix(text, "\n") {
			fmt.Println()
		}
		return nil
	default:
		return fmt.Errorf("unknown pack subcommand %q (want list, validate, or show)", sub)
	}
}

// extractRegistryFlag pulls --registry DIR (or --registry=DIR) out of
// pack arguments wherever it appears, leaving the positionals.
func extractRegistryFlag(args []string) (string, []string, error) {
	var dir string
	var positional []string
	for i := 0; i < len(args); i++ {
		arg := args[i]
		switch {
		case arg == "--registry":
			if i+1 >= len(args) {
				return "", nil, fmt.Errorf("--registry needs a directory")
			}
			dir = args[i+1]
			i++
		case strings.HasPrefix(arg, "--registry="):
			dir = strings.TrimPrefix(arg, "--registry=")
		case strings.HasPrefix(arg, "-"):
			return "", nil, fmt.Errorf("unknown pack flag %q (want --registry DIR)", arg)
		default:
			positional = append(positional, arg)
		}
	}
	return dir, positional, nil
}
