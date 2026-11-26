import type { Look, Metering, Profile } from "./api";

type Props = {
  look: Look;
  papers: Profile[];
  isSlide: boolean;
  onChange: (changes: Partial<Look>) => void;
};

// Long edge of the film frame in mm. 6x6 and 645 share a long edge in the engine.
const FORMATS = [
  { label: "135", longEdgeMm: 36 },
  { label: "645 / 6×6", longEdgeMm: 56 },
  { label: "6×7", longEdgeMm: 70 },
];
const EXPOSURE_RANGE_EV = 2;
const METERINGS: { value: Metering; label: string; hint: string }[] = [
  { value: "subject", label: "Subject", hint: "Brightens the centre of the frame. Upstream's default." },
  { value: "balanced", label: "Balanced", hint: "Averages the whole frame." },
  { value: "highlights", label: "Highlights", hint: "Protects bright areas. The rest of the image gets darker." },
];

export function Adjustments({ look, papers, isSlide, onChange }: Props) {
  return (
    <aside className="adjustments">
      {!isSlide && (
        <label>
          Print paper
          <select value={look.paper ?? ""} onChange={(event) => onChange({ paper: event.target.value })}>
            {papers.map((paper) => (
              <option key={paper.slug} value={paper.slug}>
                {paper.name}
              </option>
            ))}
          </select>
        </label>
      )}

      <div className="field">
        Film format
        <div className="segmented">
          {FORMATS.map((format) => (
            <button
              key={format.label}
              className={format.longEdgeMm === look.format_long_edge_mm ? "selected" : ""}
              onClick={() => onChange({ format_long_edge_mm: format.longEdgeMm })}
            >
              {format.label}
            </button>
          ))}
        </div>
      </div>

      <div className="field">
        Metering
        <div className="segmented">
          {METERINGS.map((metering) => (
            <button
              key={metering.value}
              title={metering.hint}
              className={metering.value === look.metering ? "selected" : ""}
              onClick={() => onChange({ metering: metering.value })}
            >
              {metering.label}
            </button>
          ))}
        </div>
      </div>

      <label>
        Exposure {look.exposure_ev >= 0 ? "+" : ""}
        {look.exposure_ev.toFixed(1)} EV
        <input
          type="range"
          min={-EXPOSURE_RANGE_EV}
          max={EXPOSURE_RANGE_EV}
          step={0.1}
          value={look.exposure_ev}
          onChange={(event) => onChange({ exposure_ev: Number(event.target.value) })}
        />
      </label>

      <label className="checkbox">
        <input
          type="checkbox"
          checked={look.grain_active}
          onChange={(event) => onChange({ grain_active: event.target.checked })}
        />
        Grain
      </label>
    </aside>
  );
}
