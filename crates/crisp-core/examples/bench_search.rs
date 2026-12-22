use std::time::Instant;

use crisp_core::{CrispEngine, FilterTab};

fn main() {
    let dir = std::env::temp_dir().join(format!("crisp_bench_{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let engine = CrispEngine::open(&dir).expect("open crisp engine");
    engine.set_max_items(60_000);

    let total = 50_000usize;
    println!("Populating {} realistic mixed clipboard entries (CJK, code, paths, OCR)...", total);

    let samples = [
        ("fn search_fuzzy_index(query: &str, limit: usize) -> Vec<Item>", "Zed", "dev.zed.Zed"),
        ("这个阶段需求有一个 做 iPhone Duo 的适配 你帮我整体看看？", "Feishu", "com.electron.lark"),
        ("file:///Users/evan/Downloads/Screen_Recording_2026-12-21.MP4", "Finder", "com.apple.finder"),
        ("https://github.com/star-evan/crisp/releases/tag/v0.1.0", "Arc", "company.thebrowser.Browser"),
        ("#6366F1", "Figma", "com.figma.Desktop"),
        ("SELECT id, kind, title FROM items WHERE is_pinned = 1 ORDER BY last_copied_ms DESC;", "TablePlus", "com.tinyapp.TablePlus"),
    ];

    let ingest_start = Instant::now();
    for i in 0..total {
        let (base, app, bundle) = samples[i % samples.len()];
        let payload = format!("{} // item #{}", base, i);
        engine.ingest_text(&payload, app, bundle).unwrap();
    }
    // Add special target items to verify precision across 50,000 items
    let img = engine
        .ingest_image(
            b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x07\x80\x00\x00\x04\x38crisp_unique_shot",
            b"thumb",
            "png",
            2560,
            1440,
            0xCAFE_BABE_1234_5678,
            "CleanShot X",
            "pl.maketheweb.cleanshotx",
        )
        .unwrap();
    engine
        .update_ocr_text(
            img.id,
            "information-presentation · Nutriq Firmware v2.4 本机精准验证矩阵",
        )
        .unwrap();

    println!(
        "Ingested {} items in {:.2}s",
        total + 1,
        ingest_start.elapsed().as_secs_f64()
    );

    let queries = [
        ("Empty query (top 80 instant wakeup)", "", FilterTab::All),
        ("Fuzzy code ('srchfzzyidx')", "srchfzzyidx", FilterTab::All),
        ("CJK phrase ('精准验证矩阵')", "精准验证矩阵", FilterTab::All),
        ("Screenshot OCR ('information-presentation')", "information-presentation", FilterTab::Images),
        ("GitHub URL ('star-evan crisp')", "star-evan crisp", FilterTab::All),
    ];

    println!("\n--- Crisp Core Search Benchmark (50,001 items in Hot Index) ---");
    for (label, q, tab) in queries {
        // Warmup
        let _ = engine.search(q, tab, 80);

        let runs = 50u32;
        let t0 = Instant::now();
        let mut matched = 0;
        for _ in 0..runs {
            let res = engine.search(q, tab, 80);
            matched = res.total_matched;
        }
        let avg_us = t0.elapsed().as_micros() as f64 / runs as f64;
        println!(
            "{:<44} -> {:>7.1} µs ({:.3} ms) | matched: {}",
            label,
            avg_us,
            avg_us / 1000.0,
            matched
        );
    }

    let _ = std::fs::remove_dir_all(&dir);
}
