import com.huanri.huanri.AdSlotArbiter;
import com.huanri.huanri.AdSlotArbiter.Kind;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/** No Android/device needed: execute the actual production global ad-slot arbiter. */
public class AdSlotArbiterRegression {
    private static void check(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    private static void exclusivityAndPriority() {
        AdSlotArbiter arbiter = new AdSlotArbiter();
        check(arbiter.active() == Kind.NONE && !arbiter.isBusy(), "starts empty");

        AdSlotArbiter.Result card = arbiter.tryAcquire(Kind.CARD);
        check(card.acquired && card.evicted == Kind.NONE, "card acquires empty slot");
        check(arbiter.active() == Kind.CARD, "card owns slot");
        long firstCount = arbiter.acquireCount();
        check(firstCount == 1L, "one recorded acquisition");

        check(!arbiter.tryAcquire(Kind.CARD).acquired, "same kind cannot stack");
        check(!arbiter.tryAcquire(Kind.FLOATING).acquired, "floating cannot preempt card");
        check(!arbiter.tryAcquire(Kind.DANMAKU).acquired, "danmaku cannot preempt card");
        arbiter.release(Kind.FLOATING);
        check(arbiter.active() == Kind.CARD, "other kind cannot release card");
        check(arbiter.acquireCount() == firstCount, "blocked triggers do not consume a slot");
        check(arbiter.acquiredAtMs() > 0L, "acquire timestamp recorded");

        arbiter.release(Kind.CARD);
        check(arbiter.active() == Kind.NONE && arbiter.acquiredAtMs() == 0L, "owner releases slot");
        AdSlotArbiter.Result danmaku = arbiter.tryAcquire(Kind.DANMAKU);
        check(danmaku.acquired, "deferred trigger acquires after release");
        AdSlotArbiter.Result floating = arbiter.tryAcquire(Kind.FLOATING);
        check(floating.acquired && floating.evicted == Kind.DANMAKU, "floating evicts danmaku");
        check(arbiter.active() == Kind.FLOATING, "floating owns slot after preemption");
        AdSlotArbiter.Result cardAgain = arbiter.tryAcquire(Kind.CARD);
        check(cardAgain.acquired && cardAgain.evicted == Kind.FLOATING, "card evicts floating");
        check(arbiter.active() == Kind.CARD, "card owns slot after preemption");
        check(!arbiter.tryAcquire(Kind.DANMAKU).acquired, "no stacking after preemption");
        arbiter.releaseAll();
        check(arbiter.active() == Kind.NONE && arbiter.acquireCount() == 4L, "releaseAll clears slot");
        AdSlotArbiter.Result reopened = arbiter.tryAcquire(Kind.CARD);
        check(reopened.acquired && arbiter.active() == Kind.CARD, "splash card re-acquires after releaseAll");
        arbiter.release(Kind.CARD);
        System.out.println("Exclusivity, priority eviction, deferred retry and wrong-kind release passed");
    }

    private static void concurrentMultiRuleExpiry() throws Exception {
        final AdSlotArbiter arbiter = new AdSlotArbiter();
        // 多条同槽位规则（例如多个开屏规则）在同一时刻到期：只允许一个持有者。
        final Kind[] kinds = {Kind.CARD};
        final int threads = 12;
        final int rounds = 250;
        final AtomicInteger owners = new AtomicInteger(0);
        final AtomicInteger maxOwners = new AtomicInteger(0);
        final AtomicInteger successes = new AtomicInteger(0);
        final AtomicInteger evictions = new AtomicInteger(0);
        final AtomicInteger failures = new AtomicInteger(0);
        final CountDownLatch start = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(threads);
        List<Future<?>> futures = new ArrayList<Future<?>>();
        try {
            for (int t = 0; t < threads; t++) {
                final int offset = t;
                futures.add(pool.submit(new Runnable() {
                    @Override public void run() {
                        try {
                            start.await();
                            for (int i = 0; i < rounds; i++) {
                                Kind kind = kinds[(i + offset) % kinds.length];
                                AdSlotArbiter.Result result = arbiter.tryAcquire(kind);
                                if (!result.acquired) continue;
                                if (result.evicted != Kind.NONE) evictions.incrementAndGet();
                                int current = owners.incrementAndGet();
                                while (current > maxOwners.get() && !maxOwners.compareAndSet(maxOwners.get(), current)) {
                                    // publish the high-water mark
                                }
                                successes.incrementAndGet();
                                try { Thread.sleep(1L); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
                                owners.decrementAndGet();
                                arbiter.release(kind);
                            }
                        } catch (Throwable error) {
                            failures.incrementAndGet();
                        }
                    }
                }));
            }
            start.countDown();
            for (Future<?> future : futures) future.get(30L, TimeUnit.SECONDS);
        } finally {
            pool.shutdownNow();
        }

        check(failures.get() == 0, "no thread failed");
        check(maxOwners.get() == 1, "never more than one simultaneous owner, got " + maxOwners.get());
        check(successes.get() > 0, "some concurrent rules acquired");
        check(arbiter.acquireCount() == successes.get(), "every acquisition recorded exactly once");
        check(arbiter.active() == Kind.NONE, "all owners released");
        check(evictions.get() == 0, "same-kind contention never evicts");
        System.out.println("Concurrent multi-rule expiry: " + threads + " rules x " + rounds
                + " polls, " + successes.get() + " acquisitions, max simultaneous owners=1 passed");
    }

    private static void concurrentMixedModes() throws Exception {
        final AdSlotArbiter arbiter = new AdSlotArbiter();
        // 混合模式会有优先级抢占，线程本地的 owner 计数会把「被抢占者」误算成仍在显示；
        // 单持有者不变量由同槽位并发测试与 monitorUsagePollSequence 的确定性序列验证。
        final Kind[] kinds = {Kind.CARD, Kind.FLOATING, Kind.DANMAKU};
        final int threads = 9;
        final int rounds = 200;
        final AtomicInteger successes = new AtomicInteger(0);
        final AtomicInteger failures = new AtomicInteger(0);
        final CountDownLatch start = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(threads);
        List<Future<?>> futures = new ArrayList<Future<?>>();
        try {
            for (int t = 0; t < threads; t++) {
                final int offset = t;
                futures.add(pool.submit(new Runnable() {
                    @Override public void run() {
                        try {
                            start.await();
                            for (int i = 0; i < rounds; i++) {
                                Kind kind = kinds[(i + offset) % kinds.length];
                                AdSlotArbiter.Result result = arbiter.tryAcquire(kind);
                                if (!result.acquired) continue;
                                successes.incrementAndGet();
                                arbiter.release(kind);
                            }
                        } catch (Throwable error) {
                            failures.incrementAndGet();
                        }
                    }
                }));
            }
            start.countDown();
            for (Future<?> future : futures) future.get(30L, TimeUnit.SECONDS);
        } finally {
            pool.shutdownNow();
        }
        check(failures.get() == 0, "no mixed-mode thread failed");
        check(successes.get() > 0, "mixed-mode rules acquired");
        check(arbiter.acquireCount() == successes.get(), "mixed-mode acquisitions recorded once");
        check(arbiter.active() == Kind.NONE, "mixed-mode slot released at end");
        System.out.println("Concurrent mixed-mode expiry: " + threads + " rules x " + rounds
                + " polls, " + successes.get() + " acquisitions, no failure and clean release passed");
    }

    /** 按 monitorUsage 的真实处理顺序模拟同一次轮询多规则/多模式同时到期。 */
    private static void monitorUsagePollSequence() {
        final AdSlotArbiter arbiter = new AdSlotArbiter();
        final int polls = 3000;
        int maxVisible = 0;
        int overlayPolls = 0;
        int notificationPolls = 0;
        for (int poll = 0; poll < polls; poll++) {
            int visible = 0;
            // 顺序与 monitorUsage 一致：时长 → 复活 → 悬浮 → 弹幕 → 通知。
            if (poll % 3 != 0) {
                if (arbiter.tryAcquire(Kind.CARD).acquired) visible++;
                if (arbiter.tryAcquire(Kind.CARD).acquired) visible++;
                if (arbiter.tryAcquire(Kind.FLOATING).acquired) visible++;
                if (arbiter.tryAcquire(Kind.DANMAKU).acquired) visible++;
                check(arbiter.active() != Kind.NONE || visible == 0, "overlay owns the slot when shown");
            }
            if (visible > 0) {
                overlayPolls++;
                // 浮层占槽时通知被 isBusy 门禁挡住，不再叠出第二条广告。
                check(arbiter.isBusy(), "notification gated while overlay active");
            } else {
                // 没有浮层时最多投放一条通知。
                notificationPolls++;
                visible = 1;
            }
            maxVisible = Math.max(maxVisible, visible);
            if (arbiter.active() != Kind.NONE) arbiter.release(arbiter.active());
            check(!arbiter.isBusy(), "poll ends with slot released");
        }
        check(maxVisible == 1, "at most one ad per poll, got " + maxVisible);
        check(overlayPolls > 0 && notificationPolls > 0, "overlay and notification paths exercised");
        check(arbiter.acquireCount() == overlayPolls, "one acquisition per overlay poll");
        System.out.println("monitorUsage poll sequence: " + polls + " polls, " + overlayPolls
                + " overlay polls, " + notificationPolls + " notification polls, max visible=1 passed");
    }

    /** 本轮反馈：无浮层时通知正常投出、关闭后 60 秒内被拦、立即测试绕过间隔与互斥。 */
    private static void notificationGatingRegression() {
        final AdSlotArbiter arbiter = new AdSlotArbiter();
        final long t0 = 5_000_000L;

        // 无浮层、无关闭记录：正常通知不被拦。
        check(!arbiter.isBusy(), "no overlay owner in idle state");
        check(!arbiter.isWithinCooldown(t0), "no cooldown in idle state");
        check(notificationAllowed(arbiter, t0, false), "notification delivered with no overlay");

        // 上一个广告关闭后 60 秒内通知被拦，到点后放行。
        arbiter.markDismissed(t0);
        check(!notificationAllowed(arbiter, t0 + 1_000L, false), "notification blocked right after close");
        check(!notificationAllowed(arbiter, t0 + 59_999L, false), "notification blocked just before interval end");
        check(notificationAllowed(arbiter, t0 + 60_000L, false), "notification allowed at interval end");

        // 浮层占槽时通知被互斥挡住；立即测试绕过互斥与间隔。
        check(arbiter.tryAcquire(Kind.FLOATING, t0 + 60_000L, false).acquired, "overlay acquires slot");
        check(!notificationAllowed(arbiter, t0 + 60_000L, false), "notification gated while overlay active");
        check(notificationAllowed(arbiter, t0 + 60_000L, true), "preview bypasses mutex");
        arbiter.markDismissed(t0 + 60_000L);
        check(notificationAllowed(arbiter, t0 + 61_000L, true), "preview bypasses interval");
        arbiter.release(Kind.FLOATING);
        arbiter.resetCooldown();
        check(notificationAllowed(arbiter, t0 + 61_000L, false), "idle again after release and reset");
        System.out.println("Notification gating: idle delivery, 60s cooldown after close, overlay mutex and preview bypass passed");
    }

    /** 与 postAdNotification 的门禁等价：bypass 时跳过互斥与间隔；真实 Kotlin 以可见浮层视图判断互斥。 */
    private static boolean notificationAllowed(AdSlotArbiter arbiter, long now, boolean bypassGates) {
        if (!bypassGates && arbiter.isBusy()) return false;
        if (!bypassGates && arbiter.isWithinCooldown(now)) return false;
        return true;
    }

    /** 老板澄清第 3 条：关掉一个广告后不能立刻弹下一个，全局最小间隔覆盖所有模式。 */
    private static void globalMinimumInterval() {
        check(AdSlotArbiter.DEFAULT_MIN_AD_INTERVAL_MS == 60_000L, "default interval is 60 seconds");
        final AdSlotArbiter arbiter = new AdSlotArbiter();
        final long t0 = 1_000_000L;
        check(arbiter.tryAcquire(Kind.CARD, t0, false).acquired, "first ad allowed");
        arbiter.release(Kind.CARD);

        // 用户关闭（跳过/记住/关闭/详情/自动关闭统一入口）→ 记录 lastDismissedAt / nextAdAllowedAt。
        arbiter.markDismissed(t0 + 1_000L);
        check(arbiter.lastDismissedAtMs() == t0 + 1_000L, "dismiss time recorded");
        check(arbiter.nextAdAllowedAtMs() == t0 + 1_000L + 60_000L, "next allowed time recorded");
        check(arbiter.isWithinCooldown(t0 + 2_000L), "cooldown active right after dismiss");

        // 间隔内所有模式（含通知）都被挡住，且没有广告持有槽位。
        final long immediate = t0 + 2_000L;
        check(!arbiter.tryAcquire(Kind.CARD, immediate, false).acquired, "card rejected right after close");
        check(!arbiter.tryAcquire(Kind.FLOATING, immediate, false).acquired, "floating rejected right after close");
        check(!arbiter.tryAcquire(Kind.DANMAKU, immediate, false).acquired, "danmaku rejected right after close");
        check(arbiter.active() == Kind.NONE, "no owner during interval");
        check(arbiter.acquireCount() == 1L, "rejected triggers do not consume a slot");

        // 边界：间隔结束前 1ms 仍拒绝，到点放行。
        check(!arbiter.tryAcquire(Kind.CARD, t0 + 61_000L - 1, false).acquired, "rejected just before interval end");
        check(arbiter.tryAcquire(Kind.FLOATING, t0 + 61_000L, false).acquired, "allowed at interval end");
        arbiter.release(Kind.FLOATING);

        // 多规则顺序触发：第一条规则关闭后另一条规则立刻到期也被拦，间隔后放行。
        arbiter.markDismissed(t0 + 61_000L);
        check(!arbiter.tryAcquire(Kind.CARD, t0 + 62_000L, false).acquired, "second rule blocked right after first close");
        check(arbiter.tryAcquire(Kind.CARD, t0 + 122_000L, false).acquired, "second rule allowed after interval");
        arbiter.release(Kind.CARD);

        // 立即测试/预览可绕过间隔。
        arbiter.markDismissed(t0 + 122_000L);
        check(arbiter.tryAcquire(Kind.DANMAKU, t0 + 123_000L, true).acquired, "preview bypasses interval");
        arbiter.release(Kind.DANMAKU);
        arbiter.resetCooldown();
        check(!arbiter.isWithinCooldown(t0 + 123_000L), "reset clears cooldown");
        System.out.println("Global minimum ad interval: 60s default, dismiss recording, all modes gated, preview bypass passed");
    }

    public static void main(String[] args) throws Exception {
        exclusivityAndPriority();
        concurrentMultiRuleExpiry();
        concurrentMixedModes();
        monitorUsagePollSequence();
        globalMinimumInterval();
        notificationGatingRegression();
    }
}
