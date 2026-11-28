use anyhow::{Context, Result, bail};
use std::io::Write;
use std::process::{Command, Stdio};

/// A hookshot generic webhook; None leaves Matrix out.
pub fn webhook() -> Option<String> {
    std::env::var("NIX_AUDIT_MATRIX_WEBHOOK")
        .ok()
        .filter(|v| !v.is_empty())
}

fn payload(text: &str) -> String {
    serde_json::json!({ "text": text }).to_string()
}

pub fn send(url: &str, text: &str) -> Result<()> {
    let mut curl = Command::new("curl")
        .args([
            "-fsS",
            "-H",
            "Content-Type: application/json",
            "--data-binary",
            "@-",
            url,
        ])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .spawn()
        .context("running curl")?;
    curl.stdin
        .take()
        .context("opening curl's stdin")?
        .write_all(payload(text).as_bytes())?;
    let status = curl.wait()?;
    if !status.success() {
        bail!("curl {status}");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wraps_markdown_in_a_text_field() {
        let body: serde_json::Value = serde_json::from_str(&payload("# a \"b\"\n| x |")).unwrap();
        assert_eq!(body, serde_json::json!({ "text": "# a \"b\"\n| x |" }));
    }
}
