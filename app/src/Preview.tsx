import { fileUrl, type OpenedImage } from "./api";
import { SlideComparison } from "./SlideComparison";
import { ViewModeSwitch, type ViewMode } from "./ViewModeSwitch";

type Props = {
  image: OpenedImage;
  previewPath: string | null;
  mode: ViewMode;
  onModeChange: (mode: ViewMode) => void;
  isHoldingCompare: boolean;
  isRendering: boolean;
};

export function Preview({ image, previewPath, mode, onModeChange, isHoldingCompare, isRendering }: Props) {
  const originalUrl = fileUrl(image.original_png);
  const resultUrl = previewPath ? fileUrl(previewPath) : null;

  return (
    <div className="preview">
      <ViewModeSwitch mode={mode} onChange={onModeChange} />
      {isRendering && <span className="preview-busy">Rendering</span>}
      <PreviewBody
        mode={mode}
        originalUrl={originalUrl}
        resultUrl={resultUrl}
        isHoldingCompare={isHoldingCompare}
      />
    </div>
  );
}

type BodyProps = {
  mode: ViewMode;
  originalUrl: string;
  resultUrl: string | null;
  isHoldingCompare: boolean;
};

function PreviewBody({ mode, originalUrl, resultUrl, isHoldingCompare }: BodyProps) {
  // Until the first film render arrives there is nothing to compare against.
  if (!resultUrl) {
    return <LabeledImage url={originalUrl} label="Original" />;
  }
  if (mode === "slide") {
    return <SlideComparison originalUrl={originalUrl} resultUrl={resultUrl} />;
  }
  if (mode === "side-by-side") {
    return (
      <div className="side-by-side">
        <LabeledImage url={originalUrl} label="Original" />
        <LabeledImage url={resultUrl} label="Film" />
      </div>
    );
  }
  return isHoldingCompare ? (
    <LabeledImage url={originalUrl} label="Original" />
  ) : (
    <LabeledImage url={resultUrl} label="Film" />
  );
}

function LabeledImage({ url, label }: { url: string; label: string }) {
  return (
    <figure className="labeled-image">
      <img src={url} alt={label} draggable={false} />
      <figcaption className="preview-label">{label}</figcaption>
    </figure>
  );
}
