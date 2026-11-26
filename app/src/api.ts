import { convertFileSrc, invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";

export type Profile = {
  slug: string;
  name: string;
  type: "negative" | "positive";
  support: "film" | "paper";
  stage: "filming" | "printing";
  use: "still" | "cine";
  target_print: string | null;
};

export type OpenedImage = {
  name: string;
  width: number;
  height: number;
  locked_ev: number;
  original_png: string;
};

export type Metering = "subject" | "balanced" | "highlights";

export type PreviewResult = {
  preview_png: string;
  original_png: string | null;
};

export type Look = {
  film: string;
  paper: string | null;
  format_long_edge_mm: number;
  exposure_ev: number;
  grain_active: boolean;
  metering: Metering;
};

export const openSelectedImage = () => invoke<OpenedImage>("open_selected");
export const listProfiles = () => invoke<Profile[]>("list_profiles");
export const renderPreview = (look: Look) => invoke<PreviewResult>("render_preview", { look });
export const fileUrl = (path: string) => convertFileSrc(path);
export const applyLook = (look: Look) => invoke<string>("apply", { look });
export const onApplyProgress = (handler: (message: string) => void) =>
  listen<string>("apply-progress", (event) => handler(event.payload));
