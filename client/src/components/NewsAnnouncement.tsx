// Annonce d'une nouveauté, montrée une seule fois à chaque personne (profil) : vue sur un
// appareil, elle ne revient pas sur les autres. Le profil garde les annonces vues sur la
// passerelle (champ seenNews) ; l'appareil en garde aussi une copie, pour ne pas la remontrer
// si la passerelle n'a pas pu être prévenue (réseau coupé au moment de fermer).
import React, { useEffect, useState } from "react";
import { CirclePlus, Clock, Check, Search, X } from "lucide-react";
import { useProfiles } from "../context/ProfileContext";
import { useRequestsEnabled } from "../hooks/useRequestsEnabled";
import { useHistoryOverlay } from "../router";

// Identifiant de l'annonce en cours : en changer pour annoncer une autre nouveauté
export const NEWS_ID = "demander";
const LOCAL_KEY = "nomad-news-seen";
const SHOW_DELAY_MS = 1200; // laisser l'accueil s'afficher d'abord

function seenLocally(profileId: string): boolean {
  try {
    const all = JSON.parse(localStorage.getItem(LOCAL_KEY) || "{}");
    return Array.isArray(all[profileId]) && all[profileId].includes(NEWS_ID);
  } catch {
    return false;
  }
}

function markLocally(profileId: string) {
  try {
    const all = JSON.parse(localStorage.getItem(LOCAL_KEY) || "{}");
    all[profileId] = [...new Set([...(Array.isArray(all[profileId]) ? all[profileId] : []), NEWS_ID])];
    localStorage.setItem(LOCAL_KEY, JSON.stringify(all));
  } catch {
    // Stockage indisponible : la passerelle s'en souvient
  }
}

const Point: React.FC<{ icon: React.ReactNode; children: React.ReactNode }> = ({ icon, children }) => (
  <li className="flex gap-3">
    <span className="w-8 h-8 rounded-full bg-card grid place-items-center flex-shrink-0 text-accent-text">{icon}</span>
    <span className="pt-1 text-[14px] leading-relaxed text-muted">{children}</span>
  </li>
);

export const NewsAnnouncement: React.FC<{
  blocked: boolean; // lecture en cours, ou déjà sur la page annoncée
  onRequestPage: boolean;
  onTry: () => void;
}> = ({ blocked, onRequestPage, onTry }) => {
  const { status, current, pickerOpen, update } = useProfiles();
  const enabled = useRequestsEnabled();
  const [open, setOpen] = useState(false);
  const [dismissed, setDismissed] = useState<string | null>(null); // profil qui vient de la fermer
  const profileId = current?.id ?? null;
  const due = dismissed !== profileId && enabled && status === "ready" && !!profileId && !current?.seenNews?.includes(NEWS_ID) && !seenLocally(profileId);

  const markSeen = () => {
    if (!profileId) return;
    setDismissed(profileId);
    markLocally(profileId);
    update(profileId, { seenNews: [NEWS_ID] }).catch(() => {});
  };

  // Déjà sur la page « Demander » : plus besoin de la présenter
  useEffect(() => {
    if (due && onRequestPage) markSeen();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [due, onRequestPage]);

  useEffect(() => {
    if (!due || blocked || pickerOpen || onRequestPage || open) return;
    const timer = window.setTimeout(() => setOpen(true), SHOW_DELAY_MS);
    return () => window.clearTimeout(timer);
  }, [due, blocked, pickerOpen, onRequestPage, open]);

  const close = () => {
    setOpen(false);
    markSeen();
  };
  useHistoryOverlay("news", open, close);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && close();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open]);

  if (!open || !profileId) return null;

  const tryIt = () => {
    close();
    // La page s'ouvre une fois la couche refermée (son entrée d'historique retirée d'abord)
    let done = false;
    const go = () => {
      if (done) return;
      done = true;
      window.removeEventListener("popstate", go);
      onTry();
    };
    window.addEventListener("popstate", go);
    window.setTimeout(go, 400);
  };

  return (
    <div className="fixed inset-0 z-[65] bg-black/60 flex items-end sm:items-center justify-center sm:p-6 anim-in" onClick={close}>
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="news-title"
        onClick={(e) => e.stopPropagation()}
        className="relative w-full sm:max-w-[460px] bg-surface rounded-t-[26px] sm:rounded-[26px] p-6 pb-[max(24px,env(safe-area-inset-bottom))] shadow-[0_30px_60px_-20px_rgba(0,0,0,.6)]"
      >
        <button type="button" onClick={close} aria-label="Fermer" className="press absolute top-4 right-4 w-9 h-9 rounded-full bg-surface2 grid place-items-center">
          <X className="w-4 h-4" />
        </button>
        <div className="w-14 h-14 rounded-2xl bg-accent grid place-items-center shadow-[0_12px_28px_-8px_rgba(229,19,29,.6)]">
          <CirclePlus className="w-7 h-7 text-white" strokeWidth={2} />
        </div>
        <div className="mt-4 text-[13px] font-semibold uppercase tracking-wide text-accent-text">Nouveau</div>
        <h2 id="news-title" className="mt-1 text-2xl font-bold tracking-[-0.02em] leading-tight">
          Demandez les films et séries qui manquent
        </h2>
        <ul className="mt-5 flex flex-col gap-3.5">
          <Point icon={<Search className="w-4 h-4" strokeWidth={2.2} />}>
            Un titre n'est pas dans Nomad ? Cherchez-le dans <strong className="text-fg font-semibold">Demander</strong> : tous les films et
            séries y sont, même ceux qu'on n'a pas encore.
          </Point>
          <Point icon={<CirclePlus className="w-4 h-4" strokeWidth={2.2} />}>
            Touchez-le puis <strong className="text-fg font-semibold">Demander</strong>. Pour une série, cochez les saisons voulues.
          </Point>
          <Point icon={<Clock className="w-4 h-4" strokeWidth={2.2} />}>
            Le téléchargement part tout seul. Le titre passe « En cours », puis arrive dans Nomad (de quelques minutes à quelques heures).
          </Point>
          <Point icon={<Check className="w-4 h-4" strokeWidth={2.6} />}>
            Déjà là ? Il est marqué « Disponible » : un bouton l'ouvre directement.
          </Point>
        </ul>
        <p className="mt-4 text-[13px] text-faint">
          Sur téléphone : depuis la Recherche, touchez « Pas dans la bibliothèque ? Demander ».
        </p>
        <div className="mt-6 flex gap-2.5">
          <button type="button" onClick={close} className="press flex-1 h-12 rounded-full bg-card font-semibold">
            Compris
          </button>
          <button type="button" onClick={tryIt} className="press flex-1 h-12 rounded-full bg-accent hover:bg-accent-hover text-white font-semibold">
            Essayer
          </button>
        </div>
      </div>
    </div>
  );
};
