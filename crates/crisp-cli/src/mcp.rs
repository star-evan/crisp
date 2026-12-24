use std::io::{self, BufRead, Write};

use crisp_core::{ClipboardSummary, CrispEngine, FilterTab};
use serde_json::{json, Value};

use crate::{copy_to_system_clipboard, format_relative_time, parse_filter_tab};

pub fn run_mcp_stdio(engine: &CrispEngine) -> io::Result<()> {
    let stdin = io::stdin();
    let stdout = io::stdout();
    let mut out = stdout.lock();

    for line_res in stdin.lock().lines() {
        let line = match line_res {
            Ok(l) => l,
            Err(_) => break,
        };
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }

        let req: Value = match serde_json::from_str(trimmed) {
            Ok(v) => v,
            Err(e) => {
                let err_resp = json!({
                    "jsonrpc": "2.0",
                    "id": Value::Null,
                    "error": { "code": -32700, "message": format!("Parse error: {}", e) }
                });
                writeln!(out, "{}", err_resp)?;
                out.flush()?;
                continue;
            }
        };

        let id = req.get("id").cloned();
        let method = req.get("method").and_then(|m| m.as_str()).unwrap_or("");

        // JSON-RPC notifications have no `id` and expect no response
        let Some(req_id) = id else {
            continue;
        };

        let response = match method {
            "initialize" => json!({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "protocolVersion": "2024-11-05",
                    "capabilities": {
                        "tools": {}
                    },
                    "serverInfo": {
                        "name": "crisp",
                        "version": env!("CARGO_PKG_VERSION")
                    }
                }
            }),
            "ping" => json!({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {}
            }),
            "tools/list" => json!({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "tools": [
                        {
                            "name": "crisp_recent",
                            "description": "List recent macOS clipboard items from Crisp (texts, code, links, colors, files, and screenshots with local PNG paths and offline Apple Vision OCR text). Sensitive API keys/secrets are automatically filtered out.",
                            "inputSchema": {
                                "type": "object",
                                "properties": {
                                    "limit": {
                                        "type": "integer",
                                        "description": "Number of recent items to return (1-50, default 10).",
                                        "default": 10
                                    },
                                    "kind": {
                                        "type": "string",
                                        "enum": ["all", "images", "text", "files", "links", "pinned"],
                                        "description": "Optional category filter.",
                                        "default": "all"
                                    }
                                }
                            }
                        },
                        {
                            "name": "crisp_search",
                            "description": "Sub-millisecond fuzzy search across Crisp clipboard history, including text recognized inside screenshots via offline Apple Vision OCR. Sensitive API keys/secrets are automatically excluded.",
                            "inputSchema": {
                                "type": "object",
                                "properties": {
                                    "query": {
                                        "type": "string",
                                        "description": "Fuzzy search query (English, CJK, code symbols, filenames, or words inside screenshots)."
                                    },
                                    "kind": {
                                        "type": "string",
                                        "enum": ["all", "images", "text", "files", "links", "pinned"],
                                        "default": "all"
                                    },
                                    "limit": {
                                        "type": "integer",
                                        "default": 10
                                    }
                                },
                                "required": ["query"]
                            }
                        },
                        {
                            "name": "crisp_get_item",
                            "description": "Get the full untruncated text, full OCR text, local image PNG path, or file paths for a specific Crisp clipboard item ID.",
                            "inputSchema": {
                                "type": "object",
                                "properties": {
                                    "id": {
                                        "type": "integer",
                                        "description": "Clipboard item ID returned by crisp_recent or crisp_search."
                                    }
                                },
                                "required": ["id"]
                            }
                        },
                        {
                            "name": "crisp_copy",
                            "description": "Copy text to the user's macOS system clipboard and record it in Crisp.",
                            "inputSchema": {
                                "type": "object",
                                "properties": {
                                    "text": {
                                        "type": "string",
                                        "description": "Text content to copy to the clipboard."
                                    }
                                },
                                "required": ["text"]
                            }
                        }
                    ]
                }
            }),
            "tools/call" => handle_tool_call(engine, req_id, req.get("params")),
            _ => json!({
                "jsonrpc": "2.0",
                "id": req_id,
                "error": { "code": -32601, "message": format!("Method not found: {}", method) }
            }),
        };

        writeln!(out, "{}", response)?;
        out.flush()?;
    }

    Ok(())
}

fn handle_tool_call(engine: &CrispEngine, req_id: Value, params: Option<&Value>) -> Value {
    let tool_name = params
        .and_then(|p| p.get("name"))
        .and_then(|n| n.as_str())
        .unwrap_or("");
    let args = params
        .and_then(|p| p.get("arguments"))
        .cloned()
        .unwrap_or_else(|| json!({}));

    let result_payload: Result<Value, String> = match tool_name {
        "crisp_recent" => {
            let limit = args
                .get("limit")
                .and_then(|v| v.as_u64())
                .unwrap_or(10)
                .clamp(1, 50) as usize;
            let kind = args
                .get("kind")
                .and_then(|v| v.as_str())
                .map(parse_filter_tab)
                .unwrap_or(FilterTab::All);

            let resp = engine.search("", kind, limit.saturating_add(15));
            let safe_items: Vec<Value> = resp
                .items
                .into_iter()
                .filter(|item| !item.is_sensitive)
                .take(limit)
                .map(summary_to_agent_json)
                .collect();

            Ok(json!({
                "count": safe_items.len(),
                "elapsed_micros": resp.elapsed_micros,
                "items": safe_items
            }))
        }
        "crisp_search" => {
            let query = args
                .get("query")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim();
            let limit = args
                .get("limit")
                .and_then(|v| v.as_u64())
                .unwrap_or(10)
                .clamp(1, 50) as usize;
            let kind = args
                .get("kind")
                .and_then(|v| v.as_str())
                .map(parse_filter_tab)
                .unwrap_or(FilterTab::All);

            let resp = engine.search(query, kind, limit.saturating_add(15));
            let safe_items: Vec<Value> = resp
                .items
                .into_iter()
                .filter(|item| !item.is_sensitive)
                .take(limit)
                .map(summary_to_agent_json)
                .collect();

            Ok(json!({
                "query": query,
                "total_matched": resp.total_matched,
                "elapsed_micros": resp.elapsed_micros,
                "items": safe_items
            }))
        }
        "crisp_get_item" => {
            let id = args.get("id").and_then(|v| v.as_i64()).unwrap_or(-1);
            if id < 0 {
                Err("Missing or invalid 'id' parameter".into())
            } else {
                match engine.get_detail(id) {
                    Ok(Some(detail)) if detail.summary.is_sensitive => Err(
                        "Item is flagged as a sensitive secret/credential and is blocked from MCP access."
                            .into(),
                    ),
                    Ok(Some(detail)) => Ok(json!({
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
                    })),
                    Ok(None) => Err(format!("Clipboard item #{} not found", id)),
                    Err(e) => Err(format!("Engine error: {}", e)),
                }
            }
        }
        "crisp_copy" => {
            let text = args.get("text").and_then(|v| v.as_str()).unwrap_or("");
            if text.is_empty() {
                Err("Missing 'text' parameter".into())
            } else {
                match copy_to_system_clipboard(engine, text) {
                    Ok(id) => Ok(json!({
                        "status": "copied",
                        "id": id,
                        "chars": text.chars().count()
                    })),
                    Err(e) => Err(e),
                }
            }
        }
        other => Err(format!("Unknown tool: {}", other)),
    };

    match result_payload {
        Ok(val) => json!({
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "content": [
                    {
                        "type": "text",
                        "text": serde_json::to_string_pretty(&val).unwrap_or_else(|_| "{}".into())
                    }
                ]
            }
        }),
        Err(msg) => json!({
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "isError": true,
                "content": [
                    {
                        "type": "text",
                        "text": msg
                    }
                ]
            }
        }),
    }
}

pub fn summary_to_agent_json(item: ClipboardSummary) -> Value {
    json!({
        "id": item.id,
        "kind": item.kind.as_str(),
        "title": item.title,
        "preview": item.preview_lines.join("\n"),
        "source_app": item.source_app,
        "badge": item.badge,
        "relative_time": format_relative_time(item.last_copied_ms),
        "width": item.width,
        "height": item.height,
        "image_path": item.image_path,
        "file_path": item.file_path,
        "ocr_snippet": item.ocr_snippet,
        "is_pinned": item.is_pinned,
        "copy_count": item.copy_count
    })
}
