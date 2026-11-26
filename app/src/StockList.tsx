import { useMemo, useState } from "react";
import type { Profile } from "./api";

type Props = {
  films: Profile[];
  selectedSlug: string | null;
  onSelect: (film: Profile) => void;
};

// Derived from upstream profile metadata. The portrait/consumer split comes with the full browser.
function categoryOf(film: Profile) {
  if (film.type === "positive") return "Slide";
  if (film.use === "cine") return "Cinema";
  return "Negative";
}
const CATEGORY_ORDER = ["Negative", "Slide", "Cinema"];

export function StockList({ films, selectedSlug, onSelect }: Props) {
  const [query, setQuery] = useState("");

  const groups = useMemo(() => {
    const matching = films.filter((film) => film.name.toLowerCase().includes(query.toLowerCase()));
    return CATEGORY_ORDER.map((category) => ({
      category,
      films: matching.filter((film) => categoryOf(film) === category),
    })).filter((group) => group.films.length > 0);
  }, [films, query]);

  return (
    <nav className="stock-list">
      <input
        className="stock-search"
        placeholder="Search film stocks"
        value={query}
        onChange={(event) => setQuery(event.target.value)}
      />
      {groups.map((group) => (
        <section key={group.category}>
          <h2>{group.category}</h2>
          {group.films.map((film) => (
            <button
              key={film.slug}
              className={film.slug === selectedSlug ? "stock selected" : "stock"}
              onClick={() => onSelect(film)}
            >
              {film.name}
            </button>
          ))}
        </section>
      ))}
    </nav>
  );
}
