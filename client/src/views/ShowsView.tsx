import React from "react";
import { fetchShows, ShowKind } from "../api";
import { usePagedList } from "../hooks/usePagedList";
import { PosterCard } from "../components/ui";
import { LibraryHeader, LoadMore, POSTER_GRID, PosterGridSkeleton } from "../components/LibraryHeader";

// Une seule bibliothèque Plex de séries, en deux onglets : « Séries » et « Animés »
const KIND_TEXT: Record<ShowKind, { title: string; one: string; many: string }> = {
  series: { title: "Séries", one: "Série", many: "séries" },
  anime: { title: "Animés", one: "Animé", many: "animés" },
};

interface ShowsViewProps {
  kind: ShowKind;
  onOpenShow: (showId: string) => void;
  sort: string; // dans l'adresse (?tri=) : conservé au retour d'une fiche
  onSortChange: (sort: string) => void;
}

export const ShowsView: React.FC<ShowsViewProps> = ({ kind, onOpenShow, sort, onSortChange }) => {
  const list = usePagedList(`shows:${kind}:${sort}`, (offset, limit) => fetchShows(offset, limit, sort, kind));
  const { items: shows, totalSize, loading } = list;
  const text = KIND_TEXT[kind];

  return (
    <div>
      <LibraryHeader
        title={text.title}
        subtitle={loading ? "Chargement…" : `${totalSize} ${text.many} disponibles`}
        sort={sort}
        onSortChange={onSortChange}
      />

      {loading ? (
        <PosterGridSkeleton />
      ) : (
        <div className={`${POSTER_GRID} anim-in`}>
          {shows.map((show) => (
            <PosterCard
              key={show.id}
              img={show.thumb}
              title={show.title}
              meta={[show.year, show.genres[0]].filter(Boolean).join(" · ") || text.one}
              onClick={() => onOpenShow(show.id)}
            />
          ))}
        </div>
      )}
      <LoadMore {...list} onLoadMore={list.loadMore} shown={shows.length} total={totalSize} />
    </div>
  );
};
