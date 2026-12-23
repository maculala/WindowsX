//! Frame-time log parsing and statistics.
//!
//! Two input formats are accepted:
//! - plain text: one `frametime_ms` value per line;
//! - CSV with a header row containing a `msBetweenPresents` column (the column
//!   name used by PresentMon-compatible frame logs). Rows are read by that
//!   column index, so extra columns are ignored.
//!
//! Empty lines, `#` comments and non-numeric header lines are skipped.
//! Non-positive or non-finite numbers are rejected: they mean a broken
//! measurement, not a fast frame.

use cx_perf::FrameStats;

const CSV_FRAMETIME_COLUMN: &str = "msBetweenPresents";

pub fn parse_frametimes(text: &str) -> Result<Vec<f64>, String> {
    let mut out = Vec::with_capacity(1024);
    let mut column: Option<usize> = None;
    let mut saw_csv = false;
    for (index, raw) in text.lines().enumerate() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.contains(',') {
            let fields: Vec<&str> = line.split(',').collect();
            if saw_csv {
                let field = match column.and_then(|col| fields.get(col)) {
                    Some(value) => value.trim(),
                    None => {
                        return Err(format!("line {}: missing frametime column", index + 1))
                    }
                };
                let ms = field.parse::<f64>().map_err(|_| {
                    format!("line {}: invalid frametime value '{field}'", index + 1)
                })?;
                if !ms.is_finite() || ms <= 0.0 {
                    return Err(format!(
                        "line {}: frametime must be finite and > 0",
                        index + 1
                    ));
                }
                out.push(ms);
            } else {
                saw_csv = true;
                column = None;
                for (position, field) in fields.iter().enumerate() {
                    if field.trim().eq_ignore_ascii_case(CSV_FRAMETIME_COLUMN) {
                        column = Some(position);
                        break;
                    }
                }
                if column.is_none() {
                    return Err(format!(
                        "line {}: CSV header has no '{CSV_FRAMETIME_COLUMN}' column",
                        index + 1
                    ));
                }
            }
            continue;
        }
        if saw_csv {
            // Mixed formats are not supported: a single-number line inside a CSV log
            // would silently change the meaning of data.
            return Err(format!(
                "line {}: unexpected non-CSV line inside a CSV frame log",
                index + 1
            ));
        }
        match line.parse::<f64>() {
            Ok(ms) if ms.is_finite() && ms > 0.0 => out.push(ms),
            Ok(_) => {
                return Err(format!(
                    "line {}: frametime must be finite and > 0",
                    index + 1
                ))
            }
            Err(_) => continue,
        }
    }
    Ok(out)
}

pub fn stats_json(stats: &FrameStats) -> String {
    format!(
        "{{\"schema\":\"core-x/frames.v1\",\"frames\":{},\"average_ms\":{:.4},\"p99_ms\":{:.4},\"p999_ms\":{:.4},\"max_ms\":{:.4},\"average_fps\":{:.3},\"low_1pct_fps\":{:.3},\"low_0_1pct_fps\":{:.3}}}",
        stats.frames,
        stats.average_ms,
        stats.p99_ms,
        stats.p999_ms,
        stats.max_ms,
        stats.average_fps,
        stats.low_1pct_fps,
        stats.low_0_1pct_fps,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use cx_perf::FrameLog;

    #[test]
    fn skips_headers_comments_and_blank_lines() {
        let text = "frametime_ms\n# captured by PresentMon-like tool\n16.7\n\n16.6\n";
        let values = parse_frametimes(text).expect("parse");
        assert_eq!(values, vec![16.7, 16.6]);
    }

    #[test]
    fn rejects_non_positive_samples() {
        assert!(parse_frametimes("16.7\n0\n").is_err());
        assert!(parse_frametimes("-5\n").is_err());
    }

    #[test]
    fn reads_presentmon_style_csv_by_column_name() {
        let text = "Application,ProcessID,msBetweenPresents,msUntilDisplayed\n\
                    Game.exe,123,16.7,15.0\nGame.exe,123,16.6,14.9\n";
        let values = parse_frametimes(text).expect("parse csv");
        assert_eq!(values, vec![16.7, 16.6]);
    }

    #[test]
    fn csv_without_frametime_column_is_rejected() {
        let text = "Application,ProcessID\nGame.exe,123\n";
        assert!(parse_frametimes(text).is_err());
    }

    #[test]
    fn mixed_csv_and_plain_lines_are_rejected() {
        let text = "App,msBetweenPresents\nGame.exe,16.7\n16.6\n";
        assert!(parse_frametimes(text).is_err());
    }

    #[test]
    fn stats_json_reports_low_fps() {
        let mut log = FrameLog::new();
        for _ in 0..990 {
            log.record(16.0).unwrap();
        }
        for _ in 0..10 {
            log.record(100.0).unwrap();
        }
        let stats = log.stats().unwrap();
        let json = stats_json(&stats);
        assert!(json.contains("\"frames\":1000"));
        assert!(json.contains("\"low_1pct_fps\":10.000"));
        assert!(json.contains("\"low_0_1pct_fps\":10.000"));
    }
}
