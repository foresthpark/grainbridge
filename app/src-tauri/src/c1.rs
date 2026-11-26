//! Capture One bridge: runs the AppleScripts in applescript/ through osascript.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

const GET_CONTEXT: &str = include_str!("../../../applescript/get_context.applescript");
const ENSURE_RECIPES: &str = include_str!("../../../applescript/ensure_recipes.applescript");
const EXPORT_SELECTED: &str = include_str!("../../../applescript/export_selected.applescript");
const DELETE_VARIANT: &str = include_str!("../../../applescript/delete_variant.applescript");
const IMPORT_FILE: &str = include_str!("../../../applescript/import_file.applescript");

pub const PROXY_RECIPE: &str = "spektrafilm proxy";
pub const FULL_RECIPE: &str = "spektrafilm full";
const EXPORT_TIMEOUT: Duration = Duration::from_secs(120);
const POLL_INTERVAL: Duration = Duration::from_millis(250);

pub struct ExportedVariant {
    pub tiff_path: PathBuf,
}

fn run_script(source: &str, args: &[&str]) -> Result<String, String> {
    let mut child = Command::new("osascript")
        .arg("-")
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Cannot run osascript: {e}"))?;
    child.stdin.take().unwrap().write_all(source.as_bytes()).map_err(|e| e.to_string())?;
    let output = child.wait_with_output().map_err(|e| e.to_string())?;
    if !output.status.success() {
        let message = String::from_utf8_lossy(&output.stderr).trim().to_string();
        return Err(if message.contains("-1743") || message.contains("not allowed") {
            "Allow this app to control Capture One in System Settings > Privacy & Security > Automation".to_string()
        } else {
            format!("Capture One script failed: {message}")
        });
    }
    Ok(String::from_utf8_lossy(&output.stdout).trim().to_string())
}

/// What Capture One reports about the currently selected variant.
pub struct Selection {
    pub is_session: bool,
    pub captures_folder: Option<PathBuf>,
    pub image_path: PathBuf,
    /// Crop long edge divided by uncropped long edge. Grain and halation are sized from this (HANDOFF section 6f).
    pub crop_fraction: f64,
}

pub fn selection() -> Result<Selection, String> {
    let report = run_script(GET_CONTEXT, &[])?;
    let field = |key: &str| {
        report.lines().find_map(|line| line.trim().strip_prefix(&format!("{key}: ")).map(str::to_string))
    };
    if field("selected_count").as_deref() != Some("1") {
        return Err("Select exactly one image in Capture One".to_string());
    }
    let long_edge = |value: Option<String>| -> Option<f64> {
        let (w, h) = value?.split_once('x').map(|(w, h)| (w.to_string(), h.to_string()))?;
        Some(w.parse::<f64>().ok()?.max(h.parse::<f64>().ok()?))
    };
    // image_dimensions can be one pixel off the export size (6719 vs 6720), so cap at 1.
    let crop_fraction = match (long_edge(field("crop_size")), long_edge(field("image_dimensions"))) {
        (Some(crop), Some(full)) if full > 0.0 => (crop / full).min(1.0),
        _ => 1.0,
    };
    Ok(Selection {
        is_session: field("document_kind").as_deref() == Some("session"),
        captures_folder: field("captures_folder").map(PathBuf::from),
        image_path: PathBuf::from(field("image_path").ok_or("Capture One did not report the image path")?),
        crop_fraction,
    })
}

/// Export the selected variant as a Linear Response proxy TIFF into `export_dir`.
pub fn export_proxy(export_dir: &Path) -> Result<ExportedVariant, String> {
    export(PROXY_RECIPE, export_dir)
}

/// Export the selected variant at full resolution.
pub fn export_full(export_dir: &Path) -> Result<ExportedVariant, String> {
    export(FULL_RECIPE, export_dir)
}

fn export(recipe: &str, export_dir: &Path) -> Result<ExportedVariant, String> {
    std::fs::create_dir_all(export_dir).map_err(|e| e.to_string())?;
    let recipes = run_script(ENSURE_RECIPES, &[export_dir.to_str().ok_or("export path is not UTF-8")?])?;
    if recipes != "ok" {
        return Err(format!("Capture One recipe settings did not apply:\n{recipes}"));
    }
    let job = run_script(EXPORT_SELECTED, &[recipe])?;
    if let Some(message) = job.strip_prefix("ERROR:") {
        return Err(if message.contains("Invalid process output folder") {
            // Seen on a new catalog: its own output folder is an unset relative path, and Capture One refuses to
            // process even when the recipe has a custom location.
            "Capture One has no valid output folder for this catalog. Open the Process tab, set an Output Location \
             for the catalog, then try again."
                .to_string()
        } else {
            format!("Capture One could not export the image:{message}")
        });
    }
    let mut parts = job.split('|');
    let (_job_id, image_id, clone_id, source_id) = (
        parts.next(),
        parts.next().unwrap_or(""),
        parts.next().unwrap_or(""),
        parts.next().unwrap_or(""),
    );

    let exported = wait_for_tiff(export_dir);
    // The clone only exists for this export. Delete it even if the export failed.
    if let Err(e) = run_script(DELETE_VARIANT, &[image_id, clone_id, source_id]) {
        eprintln!("could not delete the temporary Capture One variant: {e}");
    }
    Ok(ExportedVariant { tiff_path: exported? })
}

/// Capture One writes `name.tif.tmp` and renames it when done, so only a finished `.tif` counts.
fn wait_for_tiff(folder: &Path) -> Result<PathBuf, String> {
    let deadline = Instant::now() + EXPORT_TIMEOUT;
    while Instant::now() < deadline {
        let finished = std::fs::read_dir(folder)
            .map_err(|e| e.to_string())?
            .flatten()
            .map(|entry| entry.path())
            .find(|path| path.extension().is_some_and(|ext| ext == "tif"));
        if let Some(path) = finished {
            return Ok(path);
        }
        std::thread::sleep(POLL_INTERVAL);
    }
    Err("Capture One did not finish the export in time".to_string())
}

/// Put the rendered TIFF where Capture One will show it. Never overwrites an existing file.
/// Sessions: Capture One watches the session's Capture folder.
/// Catalogs: stage the file in ~/Pictures/Film Bridge and import it. Capture One then copies it into the library
/// according to the catalog's import settings (checked on a throwaway catalog: next to the source, by date).
pub fn place_result(selection: &Selection, rendered: &Path, film_slug: &str) -> Result<PathBuf, String> {
    let stem = selection.image_path.file_stem().unwrap_or_default().to_string_lossy().into_owned();
    let folder = match (&selection.captures_folder, selection.is_session) {
        (Some(captures), true) => captures.clone(),
        _ => catalog_staging_folder()?,
    };
    std::fs::create_dir_all(&folder).map_err(|e| e.to_string())?;
    let target = free_name(&folder, &format!("{stem}_sf_{film_slug}"));
    // Copy under a temporary name first so Capture One never sees a half-written file.
    let partial = target.with_extension("tif.partial");
    std::fs::copy(rendered, &partial).map_err(|e| format!("Cannot save the result to {}: {e}", folder.display()))?;
    std::fs::rename(&partial, &target).map_err(|e| e.to_string())?;
    if selection.is_session {
        return Ok(target);
    }

    let imported = PathBuf::from(run_script(IMPORT_FILE, &[target.to_str().ok_or("result path is not UTF-8")?])?);
    if imported.as_os_str() == "UNKNOWN" {
        return Ok(target); // Capture One has not shown it yet; keep the staged file, it may be referenced in place.
    }
    if imported != target {
        // Capture One made its own copy in the library, so the staged one is redundant.
        let _ = std::fs::remove_file(&target);
    }
    Ok(imported)
}

fn catalog_staging_folder() -> Result<PathBuf, String> {
    let home = std::env::var_os("HOME").ok_or("HOME is not set")?;
    Ok(PathBuf::from(home).join("Pictures").join("Film Bridge"))
}

fn free_name(folder: &Path, base: &str) -> PathBuf {
    let first = folder.join(format!("{base}.tif"));
    if !first.exists() {
        return first;
    }
    (2..).map(|n| folder.join(format!("{base}_{n}.tif"))).find(|path| !path.exists()).unwrap()
}
