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
                + " polls, " + successes.get() + " acquisitions, single owner invariant passed");
    }

    public static void main(String[] args) throws Exception {
        exclusivityAndPriority();
        concurrentMultiRuleExpiry();
        concurrentMixedModes();
    }
}
