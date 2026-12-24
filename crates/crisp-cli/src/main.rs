mod mcp;

use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::os::unix::fs::symlink;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

use crisp_core::{CrispEngine, FilterTab};
use serde_json::json;

const SKILL_MD_CONTENT: &str = r#"---
name: crisp
description: Query, search, and read the user's macOS clipboard history (recent text, code snippets, files, URLs, colors, and screenshots with local PNG paths and offline Apple Vision OCR text) or copy content to the clipboard via the local `crisp` CLI. Use when the user references something they just copied or screenshotted ("看我刚截的图", "查下剪贴板", "刚复制的那段代码", "copy this to my clipboard").
---

# Crisp Clipboard CLI

Use `crisp` to query the user's local macOS clipboard history (SQLite WAL + BLAKE3 CAS + Apple Vision offline OCR). Sensitive credentials (`sk-...`, `ghp_...`, AWS keys, JWTs, private keys) are automatically filtered out by default.

## Common Commands

```bash
# 1. Recent clipboard items (JSON recommended for agents)
crisp recent -n 10 --json

# 2. Recent screenshots only (returns exact local `image_path` PNG + OCR preview; use read_file on `image_path` to inspect visually!)
crisp recent --kind images -n 5 --json

# 3. Sub-millisecond fuzzy search across text, code, filenames, and text inside screenshots (OCR)
crisp search "<query>" -n 10 --json
crisp search "<query>" --kind images --json

# 4. Fetch full untruncated text, full OCR text, or file paths by item ID
crisp get <id> --json

# 5. Copy output directly to the user's macOS clipboard
printf '%s' "text to copy" | crisp copy
```

## Tips

- When the user says "看我刚截的图" / "look at my latest screenshot", run `crisp recent --kind images -n 3 --json`, then inspect the returned `image_path` directly with your image/file reading tool.
- When a `recent` or `search` preview is truncated, call `crisp get <id> --json` to read the complete `full_text` or `ocr_text`.
- Category `--kind` options: `all`, `images`, `text`, `files`, `links`, `pinned`.
"#;

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() || args[0] == "-h" || args[0] == "--help" {
        print_usage();
        return;
    }

    let cmd = args[0].as_str();
    let rest = &args[1..];

    if cmd == "setup" {
        let uninstall = rest.iter().any(|a| a == "--uninstall");
        if let Err(e) = run_setup(uninstall) {
            eprintln!("crisp setup error: {}", e);
            std::process::exit(1);
        }
        return;
    }

    let data_dir = resolve_data_dir();
    let engine = match CrispEngine::open(&data_dir) {
        Ok(e) => e,
        Err(e) => {
            eprintln!("Failed to open Crisp database at {}: {}", data_dir.display(), e);
            std::process::exit(1);
        }
    };

    let res: Result<(), String> = match cmd {
        "recent" => cmd_recent(&engine, rest),
        "search" => cmd_search(&engine, rest),
        "get" => cmd_get(&engine, rest),
        "copy" => cmd_copy(&engine, rest),
        "stats" => cmd_stats(&engine, rest),
        "mcp" => mcp::run_mcp_stdio(&engine).map_err(|e| e.to_string()),
        other => Err(format!("Unknown subcommand '{}'. Run `crisp --help`.", other)),
    };

    if let Err(e) = res {
        eprintln!("Error: {}", e);
        std::process::exit(1);
    }
}

fn resolve_data_dir() -> PathBuf {
    if let Ok(custom) = env::var("CRISP_DATA_DIR") {
        if !custom.trim().is_empty() {
            return PathBuf::from(custom);
        }
    }
    let home = env::var("HOME").unwrap_or_else(|_| ".".into());
    PathBuf::from(home).join("Library/Application Support/Crisp")
}

pub fn parse_filter_tab(s: &str) -> FilterTab {
    match s.to_ascii_lowercase().as_str() {
        "image" | "images" | "img" => FilterTab::Images,
        "text" | "code" => FilterTab::Text,
        "file" | "files" => FilterTab::Files,
        "link" | "links" | "color" | "colors" => FilterTab::LinksColors,
        "pin" | "pinned" => FilterTab::Pinned,
        _ => FilterTab::All,
    }
}

fn cmd_recent(engine: &CrispEngine, args: &[String]) -> Result<(), String> {
    let mut limit = 10usize;
    let mut filter = FilterTab::All;
    let mut as_json = false;
    let mut include_sensitive = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "-n" | "--limit" => {
                i += 1;
                if let Some(v) = args.get(i).and_then(|s| s.parse::<usize>().ok()) {
                    limit = v.clamp(1, 200);
                }
            }
            "-k" | "--kind" => {
                i += 1;
                if let Some(k) = args.get(i) {
                    filter = parse_filter_tab(k);
                }
            }
            "--json" => as_json = true,
            "--include-sensitive" => include_sensitive = true,
            _ => {}
        }
        i += 1;
    }

    let resp = engine.search("", filter, limit.saturating_add(20));
    let items: Vec<_> = resp
        .items
        .into_iter()
        .filter(|it| include_sensitive || !it.is_sensitive)
        .take(limit)
        .collect();

    if as_json {
        let out = json!({
            "count": items.len(),
            "elapsed_micros": resp.elapsed_micros,
            "items": items.into_iter().map(mcp::summary_to_agent_json).collect::<Vec<_>>()
        });
        println!("{}", serde_json::to_string_pretty(&out).unwrap());
    } else {
        print_human_items(&items, resp.elapsed_micros);
    }
    Ok(())
}

fn cmd_search(engine: &CrispEngine, args: &[String]) -> Result<(), String> {
    let mut query_parts: Vec<String> = Vec::new();
    let mut limit = 10usize;
    let mut filter = FilterTab::All;
    let mut as_json = false;
    let mut include_sensitive = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "-n" | "--limit" => {
                i += 1;
                if let Some(v) = args.get(i).and_then(|s| s.parse::<usize>().ok()) {
                    limit = v.clamp(1, 200);
                }
            }
            "-k" | "--kind" => {
                i += 1;
                if let Some(k) = args.get(i) {
                    filter = parse_filter_tab(k);
                }
            }
            "--json" => as_json = true,
            "--include-sensitive" => include_sensitive = true,
            other => query_parts.push(other.to_string()),
        }
        i += 1;
    }

    let query = query_parts.join(" ");
    let resp = engine.search(&query, filter, limit.saturating_add(20));
    let items: Vec<_> = resp
        .items
        .into_iter()
        .filter(|it| include_sensitive || !it.is_sensitive)
        .take(limit)
        .collect();

    if as_json {
        let out = json!({
            "query": query,
            "total_matched": resp.total_matched,
            "elapsed_micros": resp.elapsed_micros,
            "items": items.into_iter().map(mcp::summary_to_agent_json).collect::<Vec<_>>()
        });
        println!("{}", serde_json::to_string_pretty(&out).unwrap());
    } else {
        print_human_items(&items, resp.elapsed_micros);
    }
    Ok(())
}

fn cmd_get(engine: &CrispEngine, args: &[String]) -> Result<(), String> {
    let mut id_opt: Option<i64> = None;
    let mut as_json = false;
    let mut raw_only = false;
    let mut include_sensitive = false;

    for a in args {
        match a.as_str() {
            "--json" => as_json = true,
            "--raw" => raw_only = true,
            "--include-sensitive" => include_sensitive = true,
            other => {
                if id_opt.is_none() {
                    if let Ok(parsed) = other.parse::<i64>() {
                        id_opt = Some(parsed);
                    }
                }
            }
        }
    }

    let id = id_opt.ok_or_else(|| "Usage: crisp get <id> [--json] [--raw]".to_string())?;
    let detail = engine
        .get_detail(id)
        .map_err(|e| e.to_string())?
        .ok_or_else(|| format!("Item #{} not found", id))?;

    if detail.summary.is_sensitive && !include_sensitive {
        return Err(
            "Item is flagged as sensitive (API key/secret). Pass --include-sensitive to read."
                .into(),
        );
    }

    if as_json {
        let out = json!({
            "id": detail.summary.id,
            "kind": detail.summary.kind.as_str(),
            "title": detail.summary.title,
            "source_app": detail.summary.source_app,
            "badge": detail.summary.badge,
            "relative_time": format_relative_time(detail.summary.last_copied_ms),
            "width": detail.summary.width,
            "height": detail.summary.height,
            "image_path": detail.summary.image_path,
            "file_path": detail.summary.file_path,
            "extra_files": detail.extra_files,
            "full_text": detail.full_text,
            "ocr_text": detail.ocr_text,
            "is_pinned": detail.summary.is_pinned,
            "copy_count": detail.summary.copy_count
        });
        println!("{}", serde_json::to_string_pretty(&out).unwrap());
    } else if raw_only {
        if !detail.full_text.is_empty() {
            print!("{}", detail.full_text);
        } else if !detail.ocr_text.is_empty() {
            print!("{}", detail.ocr_text);
        } else if let Some(ref p) = detail.summary.image_path.or(detail.summary.file_path) {
            println!("{}", p);
        }
    } else {
        println!(
            "#{} [{}] {} ({} · {})",
            detail.summary.id,
            detail.summary.kind.as_str(),
            detail.summary.title,
            detail.summary.source_app,
            format_relative_time(detail.summary.last_copied_ms)
        );
        if let Some(ref img) = detail.summary.image_path {
            println!("image_path: {}", img);
        }
        if let Some(ref fp) = detail.summary.file_path {
            println!("file_path:  {}", fp);
        }
        if !detail.ocr_text.is_empty() {
            println!("--- OCR ---\n{}", detail.ocr_text);
        }
        if !detail.full_text.is_empty() {
            println!("--- TEXT ---\n{}", detail.full_text);
        }
    }
    Ok(())
}

fn cmd_copy(engine: &CrispEngine, args: &[String]) -> Result<(), String> {
    let text = if !args.is_empty() {
        args.join(" ")
    } else {
        let mut buf = String::new();
        io::stdin()
            .read_to_string(&mut buf)
            .map_err(|e| format!("Failed reading stdin: {}", e))?;
        buf
    };

    if text.is_empty() {
        return Err("No text provided via arguments or stdin".into());
    }
    let id = copy_to_system_clipboard(engine, &text)?;
    println!("Copied {} chars (item #{})", text.chars().count(), id);
    Ok(())
}

pub fn copy_to_system_clipboard(engine: &CrispEngine, text: &str) -> Result<i64, String> {
    let mut child = Command::new("/usr/bin/pbcopy")
        .stdin(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Failed to launch pbcopy: {}", e))?;

    if let Some(mut stdin) = child.stdin.take() {
        stdin
            .write_all(text.as_bytes())
            .map_err(|e| format!("Failed writing to pbcopy: {}", e))?;
    }
    let status = child.wait().map_err(|e| e.to_string())?;
    if !status.success() {
        return Err("pbcopy exited with non-zero status".into());
    }

    let res = engine
        .ingest_text(text, "Crisp CLI", "dev.star-evan.crisp")
        .map_err(|e| e.to_string())?;
    Ok(res.id)
}

fn cmd_stats(engine: &CrispEngine, args: &[String]) -> Result<(), String> {
    let st = engine.stats();
    if args.iter().any(|a| a == "--json") {
        println!("{}", serde_json::to_string_pretty(&st).unwrap());
    } else {
        println!(
            "Crisp Storage: {} items ({} images, {} files, {} pinned) · DB {} B · CAS {} B",
            st.total_items, st.image_items, st.file_items, st.pinned_items, st.db_bytes, st.cas_bytes
        );
    }
    Ok(())
}

fn run_setup(uninstall: bool) -> Result<(), String> {
    let home = PathBuf::from(env::var("HOME").map_err(|_| "HOME not set")?);
    let bin_dir = home.join(".local/bin");
    let bin_link = bin_dir.join("crisp");
    let skill_dir = home.join(".agents/skills/crisp");
    let skill_file = skill_dir.join("SKILL.md");

    if uninstall {
        let _ = fs::remove_file(&bin_link);
        let _ = fs::remove_dir_all(&skill_dir);
        for extra in [
            home.join(".claude/skills/crisp"),
            home.join(".codex/skills/crisp"),
        ] {
            let _ = fs::remove_file(&extra);
        }
        println!("Removed ~/.local/bin/crisp and global crisp Agent Skill.");
        return Ok(());
    }

    // 1. Symlink CLI into ~/.local/bin/crisp
    fs::create_dir_all(&bin_dir).map_err(|e| e.to_string())?;
    let app_cli = PathBuf::from("/Applications/Crisp.app/Contents/MacOS/crisp-cli");
    let target_exe = if app_cli.exists() {
        app_cli
    } else {
        env::current_exe().map_err(|e| e.to_string())?
    };

    if bin_link.exists() || bin_link.symlink_metadata().is_ok() {
        let _ = fs::remove_file(&bin_link);
    }
    symlink(&target_exe, &bin_link).map_err(|e| format!("symlink failed: {}", e))?;

    // 2. Write canonical ~/.agents/skills/crisp/SKILL.md
    fs::create_dir_all(&skill_dir).map_err(|e| e.to_string())?;
    fs::write(&skill_file, SKILL_MD_CONTENT).map_err(|e| e.to_string())?;

    // 3. Sync across Claude Code / Codex / Antigravity
    let skill_sync = home.join(".local/bin/skill-sync");
    if skill_sync.exists() {
        let _ = Command::new(&skill_sync).status();
    } else {
        for client_dir in [home.join(".claude/skills"), home.join(".codex/skills")] {
            if let Some(parent) = client_dir.parent() {
                if parent.exists() {
                    let _ = fs::create_dir_all(&client_dir);
                    let link = client_dir.join("crisp");
                    if link.exists() || link.symlink_metadata().is_ok() {
                        let _ = fs::remove_file(&link);
                    }
                    let _ = symlink(&skill_dir, &link);
                }
            }
        }
    }

    println!("✓ Linked CLI:   {} -> {}", bin_link.display(), target_exe.display());
    println!("✓ Installed Skill: {}", skill_file.display());
    Ok(())
}

fn print_human_items(items: &[crisp_core::ClipboardSummary], elapsed_micros: u64) {
    if items.is_empty() {
        println!("No matching items ({:.2} ms)", elapsed_micros as f64 / 1000.0);
        return;
    }
    for item in items {
        let pin = if item.is_pinned { "📌 " } else { "" };
        let preview = item
            .ocr_snippet
            .as_deref()
            .or_else(|| item.preview_lines.first().map(|s| s.as_str()))
            .unwrap_or(&item.title);
        println!(
            "#{:<5} [{:<5}] {}{}  ({} · {})",
            item.id,
            item.kind.as_str(),
            pin,
            preview.replace('\n', " "),
            item.source_app,
            format_relative_time(item.last_copied_ms)
        );
        if let Some(ref p) = item.image_path {
            println!("       ↳ {}", p);
        } else if let Some(ref fp) = item.file_path {
            println!("       ↳ {}", fp);
        }
    }
    println!(
        "\n{} items ({:.2} ms)",
        items.len(),
        elapsed_micros as f64 / 1000.0
    );
}

pub fn format_relative_time(unix_ms: i64) -> String {
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    let diff = (now_ms - unix_ms).max(0) / 1000;
    if diff < 10 {
        "now".into()
    } else if diff < 60 {
        format!("{}s", diff)
    } else if diff < 3600 {
        format!("{}m", diff / 60)
    } else if diff < 86400 {
        format!("{}h", diff / 3600)
    } else {
        format!("{}d", diff / 86400)
    }
}

fn print_usage() {
    println!(
        "crisp {} — Sub-millisecond CLI & MCP server for Crisp clipboard history

USAGE:
  crisp recent [-n 10] [--kind all|images|text|files|links|pinned] [--json]
  crisp search <query> [-n 10] [--kind ...] [--json]
  crisp get <id> [--json] [--raw]
  crisp copy [text...]          (or pipe via stdin)
  crisp stats [--json]
  crisp mcp                     (stdio MCP server for Claude Desktop / MCP clients)
  crisp setup [--uninstall]     (link ~/.local/bin/crisp & install Agent Skill)

PRIVACY:
  Sensitive secrets (API keys, PATs, JWTs, private keys) are excluded by default.
  Pass --include-sensitive on CLI commands to explicitly view them.",
        env!("CARGO_PKG_VERSION")
    );
}
