mod c1;
mod worker;

use serde::Serialize;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Emitter, Manager, State};
use worker::Worker;

const PREVIEW_LONG_EDGE_PX: u64 = 1000;

struct AppState {
    worker: Worker,
    cache_dir: PathBuf,
    open_image: Mutex<Option<OpenImage>>,
}

const DEFAULT_METERING: &str = "subject";

struct OpenImage {
    id: String,
    source_image_path: PathBuf,
    crop_fraction: f64,
    preview_dir: PathBuf,
    files_written: u64,
    // The original is shown with the same locked exposure as the film render, so it follows the metering choice.
    original_metering: String,
}

#[derive(Serialize)]
struct PreviewResult {
    preview_png: String,
    /// Set when the original had to be re-rendered because the metering changed.
    original_png: Option<String>,
}

#[derive(Serialize)]
struct OpenedImage {
    name: String,
    width: u64,
    height: u64,
    locked_ev: f64,
    original_png: String,
}

// ponytail: these commands block a runtime thread while the engine works. Fine for one user and one job;
// move to spawn_blocking if the UI ever stalls.
/// Export the image selected in Capture One and open it in the engine.
#[tauri::command]
async fn open_selected(state: State<'_, AppState>) -> Result<OpenedImage, String> {
    let selection = c1::selection()?;
    let export_dir = state.cache_dir.join("exports").join(unix_millis().to_string());
    let exported = c1::export_proxy(&export_dir)?;
    let path = exported.tiff_path.to_str().ok_or("export path is not UTF-8")?;

    let opened = state.worker.call("open_image", json!({ "path": path }))?;
    let image_id = opened["image"].as_str().ok_or("engine returned no image id")?.to_string();

    let preview_dir = state.cache_dir.join("previews").join(&image_id);
    std::fs::create_dir_all(&preview_dir).map_err(|e| e.to_string())?;
    let original_png = preview_dir.join("original.png");
    state.worker.call("render", json!({
        "image": image_id, "look": { "metering": DEFAULT_METERING }, "mode": "original",
        "out_path": original_png, "long_edge": PREVIEW_LONG_EDGE_PX,
    }))?;

    *state.open_image.lock().unwrap() = Some(OpenImage {
        id: image_id,
        source_image_path: selection.image_path,
        crop_fraction: selection.crop_fraction,
        preview_dir, files_written: 0,
        original_metering: DEFAULT_METERING.to_string(),
    });
    Ok(OpenedImage {
        name: exported.tiff_path.file_stem().unwrap_or_default().to_string_lossy().into_owned(),
        width: opened["width"].as_u64().unwrap_or(0),
        height: opened["height"].as_u64().unwrap_or(0),
        locked_ev: opened["locked_ev"].as_f64().unwrap_or(0.0),
        original_png: original_png.to_string_lossy().into_owned(),
    })
}

#[tauri::command]
async fn list_profiles(state: State<'_, AppState>) -> Result<Value, String> {
    Ok(state.worker.call("list_profiles", json!({}))?["profiles"].clone())
}

/// Render the open image with a look. Also re-renders the original when the look's metering changed.
#[tauri::command]
async fn render_preview(state: State<'_, AppState>, look: Value) -> Result<PreviewResult, String> {
    let metering = look["metering"].as_str().unwrap_or(DEFAULT_METERING).to_string();
    let (image_id, crop_fraction, preview_path, original_path) = {
        let mut guard = state.open_image.lock().unwrap();
        let open = guard.as_mut().ok_or("Open an image from Capture One first")?;
        // New file names each time, so the webview never shows a cached image.
        open.files_written += 1;
        let preview_path = open.preview_dir.join(format!("preview-{}.png", open.files_written));
        let needs_original = metering != open.original_metering;
        if needs_original {
            open.files_written += 1;
            open.original_metering = metering.clone();
        }
        let original_path = needs_original.then(|| open.preview_dir.join(format!("original-{}.png", open.files_written)));
        (open.id.clone(), open.crop_fraction, preview_path, original_path)
    };
    if let Some(path) = &original_path {
        state.worker.call("render", json!({
            "image": image_id, "look": { "metering": metering }, "mode": "original",
            "out_path": path, "long_edge": PREVIEW_LONG_EDGE_PX,
        }))?;
    }
    state.worker.call("render", json!({
        "image": image_id, "look": look, "mode": "preview",
        "out_path": preview_path, "long_edge": PREVIEW_LONG_EDGE_PX, "crop_fraction": crop_fraction,
    }))?;
    Ok(PreviewResult {
        preview_png: preview_path.to_string_lossy().into_owned(),
        original_png: original_path.map(|path| path.to_string_lossy().into_owned()),
    })
}

/// Render the open image at full resolution and add the result to Capture One. Takes minutes on large files.
#[tauri::command]
async fn apply(app: AppHandle, state: State<'_, AppState>, look: Value) -> Result<String, String> {
    let (source_image_path, crop_fraction) = {
        let guard = state.open_image.lock().unwrap();
        let open = guard.as_ref().ok_or("Open an image from Capture One first")?;
        (open.source_image_path.clone(), open.crop_fraction)
    };
    // The export uses whatever is selected in Capture One right now, so make sure it is still the same image.
    let selection = c1::selection()?;
    if selection.image_path != source_image_path {
        return Err(format!("The selection in Capture One changed. Select {} again.", source_image_path.display()));
    }
    let film = look["film"].as_str().ok_or("Choose a film stock first")?.to_string();

    let progress = |message: &str| {
        let _ = app.emit("apply-progress", message);
    };
    progress("Exporting full resolution from Capture One");
    let export_dir = state.cache_dir.join("exports").join(format!("{}-full", unix_millis()));
    let exported = c1::export_full(&export_dir)?;

    progress("Rendering at full resolution. This can take several minutes.");
    let opened = state.worker.call("open_image", json!({ "path": exported.tiff_path }))?;
    let full_image_id = opened["image"].as_str().ok_or("engine returned no image id")?.to_string();
    let results_dir = state.cache_dir.join("results");
    std::fs::create_dir_all(&results_dir).map_err(|e| e.to_string())?;
    let rendered = results_dir.join(format!("{}.tif", unix_millis()));
    let render = state.worker.call("render", json!({
        "image": full_image_id, "look": look, "mode": "full",
        "out_path": rendered, "crop_fraction": crop_fraction,
    }));
    let _ = state.worker.call("close_image", json!({ "image": full_image_id }));
    render?;

    progress("Adding the result to Capture One");
    let placed = c1::place_result(&selection, &rendered, &film)?;
    let _ = std::fs::remove_file(&rendered);
    let _ = std::fs::remove_dir_all(&export_dir);
    Ok(placed.to_string_lossy().into_owned())
}

fn unix_millis() -> u128 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis()).unwrap_or(0)
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .setup(|app| {
            let data_dir = app.path().app_data_dir()?;
            let cache_dir = app.path().app_cache_dir()?;
            // Unix socket paths are limited to 103 bytes, so keep the run folder short.
            let worker = Worker::new(data_dir.join("run"), data_dir.join("logs").join("worker.log"));
            app.manage(AppState { worker, cache_dir, open_image: Mutex::new(None) });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![open_selected, list_profiles, render_preview, apply])
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}
