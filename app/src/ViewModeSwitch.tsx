export type ViewMode = "result" | "slide" | "side-by-side";

type Props = {
  mode: ViewMode;
  onChange: (mode: ViewMode) => void;
};

const ICON_PROPS = { width: 18, height: 18, viewBox: "0 0 18 18", fill: "none", stroke: "currentColor", strokeWidth: 1.5 };

const MODES: { mode: ViewMode; label: string; icon: React.ReactNode }[] = [
  {
    mode: "result",
    label: "Result only",
    icon: (
      <svg {...ICON_PROPS}>
        <rect x="2.5" y="3.5" width="13" height="11" rx="1.5" />
      </svg>
    ),
  },
  {
    mode: "slide",
    label: "Slide to compare",
    icon: (
      <svg {...ICON_PROPS}>
        <rect x="2.5" y="3.5" width="13" height="11" rx="1.5" />
        <path d="M9 3.5v11" />
        <path d="M6.5 7.5 5 9l1.5 1.5M11.5 7.5 13 9l-1.5 1.5" />
      </svg>
    ),
  },
  {
    mode: "side-by-side",
    label: "Side by side",
    icon: (
      <svg {...ICON_PROPS}>
        <rect x="1.5" y="4.5" width="6.5" height="9" rx="1.2" />
        <rect x="10" y="4.5" width="6.5" height="9" rx="1.2" />
      </svg>
    ),
  },
];

export function ViewModeSwitch({ mode, onChange }: Props) {
  return (
    <div className="view-mode-switch" role="group" aria-label="View mode">
      {MODES.map((option) => (
        <button
          key={option.mode}
          className={option.mode === mode ? "selected" : ""}
          title={option.label}
          aria-label={option.label}
          aria-pressed={option.mode === mode}
          onClick={() => onChange(option.mode)}
        >
          {option.icon}
        </button>
      ))}
    </div>
  );
}
