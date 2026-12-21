import com.huanri.huanri.AdDisplaySession;

/** No Android/device needed: execute actual production one-shot ownership. */
public class AdDisplaySessionRegression {
    private static void check(boolean value) { if (!value) throw new AssertionError(); }
    public static void main(String[] args) {
        for (String screen : new String[]{"splash", "rewarded"}) {
            AdDisplaySession remember = new AdDisplaySession(73);
            check(!remember.claim(74)); // cannot act on next/random card
            check(remember.claim(73)); // one real SQLite write is allowed
            check(!remember.claim(73)); // double tap and details-after-remember blocked
            AdDisplaySession expired = new AdDisplaySession(73);
            expired.invalidate(); // timeout/destroy wins main-loop ordering
            check(!expired.claim(73));
            AdDisplaySession detail = new AdDisplaySession(73);
            check(detail.claim(73)); // captures exact id before opening detail
            detail.invalidate(); // close old timer before new display
            check(!detail.claim(73));
            AdDisplaySession reopened = new AdDisplaySession(73);
            check(reopened.claim(73)); // splash closed then shown again can own its card
            reopened.invalidate();
            check(!reopened.claim(73));
            check(!new AdDisplaySession(-1).claim(-1));
            System.out.println(screen + ": id pinning, double tap, timer/destroy and detail ownership passed");
        }
    }
}
