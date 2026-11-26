import { useEffect, useMemo, useRef, useState } from "react";
import { Adjustments } from "./Adjustments";
import { applyLook, listProfiles, onApplyProgress, openSelectedImage, renderPreview, type Look, type OpenedImage, type Profile } from "./api";
import { Preview } from "./Preview";
import { StockList } from "./StockList";
import type { ViewMode } from "./ViewModeSwitch";

const RENDER_DEBOUNCE_MS = 150;
const COMPARE_KEY = "\\";

const DEFAULT_LOOK_SETTINGS = { format_long_edge_mm: 36, exposure_ev: 0, grain_active: true, metering: "subject" as const };

export default function App() {
  const [profiles, setProfiles] = useState<Profile[]>([]);
  const [image, setImage] = useState<OpenedImage | null>(null);
  const [look, setLook] = useState<Look | null>(null);
  const [previewPath, setPreviewPath] = useState<string | null>(null);
  const [isOpening, setIsOpening] = useState(false);
  const [isRendering, setIsRendering] = useState(false);
  const [isHoldingCompare, setIsHoldingCompare] = useState(false);
  const [applyStatus, setApplyStatus] = useState<string | null>(null);
  const [isApplying, setIsApplying] = useState(false);
  const [viewMode, setViewMode] = useState<ViewMode>("result");
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const latestRequest = useRef(0);

  const films = useMemo(() => profiles.filter((profile) => profile.stage === "filming"), [profiles]);
  const papers = useMemo(() => profiles.filter((profile) => profile.stage === "printing"), [profiles]);
  const selectedFilm = films.find((film) => film.slug === look?.film);
  const isSlide = selectedFilm?.type === "positive";

  useEffect(() => {
    listProfiles().then(setProfiles).catch((error) => setErrorMessage(String(error)));
  }, []);

  useEffect(() => {
    const onKey = (isDown: boolean) => (event: KeyboardEvent) => {
      if (event.key === COMPARE_KEY) setIsHoldingCompare(isDown);
    };
    const onKeyDown = onKey(true);
    const onKeyUp = onKey(false);
    window.addEventListener("keydown", onKeyDown);
    window.addEventListener("keyup", onKeyUp);
    return () => {
      window.removeEventListener("keydown", onKeyDown);
      window.removeEventListener("keyup", onKeyUp);
    };
  }, []);

  useEffect(() => {
    const unlisten = onApplyProgress(setApplyStatus);
    return () => {
      unlisten.then((stop) => stop());
    };
  }, []);

  // Render after the look settles. Only the newest request may update the preview.
  useEffect(() => {
    if (!look || !image) return;
    const request = ++latestRequest.current;
    setIsRendering(true);
    const timer = setTimeout(() => {
      renderPreview(look)
        .then((result) => {
          if (request !== latestRequest.current) return;
          setPreviewPath(result.preview_png);
          const newOriginal = result.original_png;
          if (newOriginal) setImage((current) => (current ? { ...current, original_png: newOriginal } : current));
        })
        .catch((error) => {
          if (request === latestRequest.current) setErrorMessage(String(error));
        })
        .finally(() => {
          if (request === latestRequest.current) setIsRendering(false);
        });
    }, RENDER_DEBOUNCE_MS);
    return () => clearTimeout(timer);
  }, [look, image]);

  async function openFromCaptureOne() {
    setErrorMessage(null);
    setIsOpening(true);
    try {
      setImage(await openSelectedImage());
      setPreviewPath(null);
    } catch (error) {
      setErrorMessage(String(error));
    } finally {
      setIsOpening(false);
    }
  }

  async function apply() {
    if (!look) return;
    setErrorMessage(null);
    setIsApplying(true);
    try {
      const placedPath = await applyLook(look);
      setApplyStatus(`Added ${placedPath.split("/").pop()} to Capture One`);
    } catch (error) {
      setApplyStatus(null);
      setErrorMessage(String(error));
    } finally {
      setIsApplying(false);
    }
  }

  function selectFilm(film: Profile) {
    setLook((current) => ({
      ...(current ?? DEFAULT_LOOK_SETTINGS),
      film: film.slug,
      paper: film.type === "positive" ? null : film.target_print,
    }));
  }

  function changeLook(changes: Partial<Look>) {
    setLook((current) => (current ? { ...current, ...changes } : current));
  }

  return (
    <div className="app">
      <header>
        <button onClick={openFromCaptureOne} disabled={isOpening || isApplying}>
          {isOpening ? "Opening" : "Open selected image"}
        </button>
        <span className="image-name">{image ? `${image.name}  ${image.width}×${image.height}` : "No image open"}</span>
        {applyStatus && <span className="apply-status">{applyStatus}</span>}
        <button
          className="compare"
          disabled={!image || !previewPath || viewMode !== "result"}
          onPointerDown={() => setIsHoldingCompare(true)}
          onPointerUp={() => setIsHoldingCompare(false)}
          onPointerLeave={() => setIsHoldingCompare(false)}
        >
          Hold to compare ({COMPARE_KEY})
        </button>
        <button className="apply" onClick={apply} disabled={!look || !previewPath || isApplying}>
          {isApplying ? "Applying" : "Apply"}
        </button>
      </header>

      {errorMessage && <p className="error">{errorMessage}</p>}

      <main>
        <StockList films={films} selectedSlug={look?.film ?? null} onSelect={selectFilm} />
        <section className="center">
          {image ? (
            <Preview
              image={image}
              previewPath={previewPath}
              mode={viewMode}
              onModeChange={setViewMode}
              isHoldingCompare={isHoldingCompare}
              isRendering={isRendering}
            />
          ) : (
            <p className="empty">Select an image in Capture One, then choose Open selected image.</p>
          )}
        </section>
        {look && <Adjustments look={look} papers={papers} isSlide={isSlide} onChange={changeLook} />}
      </main>
    </div>
  );
}
