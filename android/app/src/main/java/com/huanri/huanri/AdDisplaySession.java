package com.huanri.huanri;

/** Per-display, one-shot action ownership. All Android callers run on main. */
public final class AdDisplaySession {
    public final int cardId;
    private boolean active = true;

    public AdDisplaySession(int cardId) { this.cardId = cardId; }

    public boolean claim(int currentCardId) {
        if (!active || cardId < 0 || currentCardId != cardId) return false;
        active = false;
        return true;
    }

    public void invalidate() { active = false; }
}
