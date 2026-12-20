package com.huanri.huanri;

/**
 * 全局广告互斥调度：同一时刻只允许一个浮层广告持有屏幕。
 * 优先级 CARD（开屏/插屏/全屏） > FLOATING（悬浮气泡） > DANMAKU（弹幕）。
 * 同优先级不能抢占；高优先级可以抢占低优先级，并把被抢占者交给调用方移除。
 * 所有状态转移都在 synchronized 内完成，同一轮询里多条规则同时到期也只会产生一个持有者。
 */
public final class AdSlotArbiter {
    public enum Kind {
        NONE(0), DANMAKU(1), FLOATING(2), CARD(3);

        public final int rank;

        Kind(int rank) { this.rank = rank; }
    }

    /** tryAcquire 的结果：evicted 非空时调用方必须先移除对应的旧浮层。 */
    public static final class Result {
        public final boolean acquired;
        public final Kind evicted;

        private Result(boolean acquired, Kind evicted) {
            this.acquired = acquired;
            this.evicted = evicted;
        }
    }

    private Kind active = Kind.NONE;
    private long acquiredAtMs = 0L;
    private long acquireCount = 0L;

    public synchronized Result tryAcquire(Kind kind) {
        if (kind == null || kind == Kind.NONE) return new Result(false, Kind.NONE);
        if (active == kind) return new Result(false, Kind.NONE);
        if (active != Kind.NONE && kind.rank <= active.rank) return new Result(false, Kind.NONE);
        final Kind evicted = active;
        active = kind;
        acquiredAtMs = System.currentTimeMillis();
        acquireCount += 1L;
        return new Result(true, evicted);
    }

    /** 只有当前持有者自己释放才生效，避免旧浮层的延迟清理误伤新广告。 */
    public synchronized void release(Kind kind) {
        if (kind == null || kind == Kind.NONE || active != kind) return;
        active = Kind.NONE;
        acquiredAtMs = 0L;
    }

    public synchronized void releaseAll() {
        active = Kind.NONE;
        acquiredAtMs = 0L;
    }

    public synchronized Kind active() { return active; }

    public synchronized boolean isBusy() { return active != Kind.NONE; }

    public synchronized long acquiredAtMs() { return acquiredAtMs; }

    public synchronized long acquireCount() { return acquireCount; }
}
