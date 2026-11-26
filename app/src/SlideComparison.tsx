import { useRef, useState } from "react";

type Props = {
  originalUrl: string;
  resultUrl: string;
};

const START_POSITION_PERCENT = 50;

/** Original on the left of the divider, film result on the right. Drag anywhere to move the divider. */
export function SlideComparison({ originalUrl, resultUrl }: Props) {
  const [positionPercent, setPositionPercent] = useState(START_POSITION_PERCENT);
  const containerRef = useRef<HTMLDivElement>(null);

  function moveDividerTo(clientX: number) {
    const box = containerRef.current?.getBoundingClientRect();
    if (!box) return;
    const percent = ((clientX - box.left) / box.width) * 100;
    setPositionPercent(Math.min(100, Math.max(0, percent)));
  }

  return (
    <div
      ref={containerRef}
      className="slide-comparison"
      onPointerDown={(event) => {
        event.currentTarget.setPointerCapture(event.pointerId);
        moveDividerTo(event.clientX);
      }}
      onPointerMove={(event) => {
        if (event.currentTarget.hasPointerCapture(event.pointerId)) moveDividerTo(event.clientX);
      }}
    >
      <img src={resultUrl} alt="Film" draggable={false} />
      <img
        className="slide-original"
        src={originalUrl}
        alt="Original"
        draggable={false}
        style={{ clipPath: `inset(0 ${100 - positionPercent}% 0 0)` }}
      />
      <div className="slide-divider" style={{ left: `${positionPercent}%` }}>
        <span className="slide-handle">‹ ›</span>
      </div>
      <span className="preview-label">Original</span>
      <span className="preview-label right">Film</span>
    </div>
  );
}
