package com.huanri.huanri;

/**
 * 全局广告互斥调度：同一时刻只允许一个浮层广告持有屏幕。
 * 优先级 CARD（开屏/插屏/全屏） > FLOATING（悬浮气泡） > DANMAKU（弹幕）。
 * 同优先级不能抢占；高优先级可以抢占低优先级，并把被抢占者交给调用方移除。
 * 所有状态转移都在 synchronized 内完成，同一轮询里多条规则同时到期也只会产生一个持有者。
 * 另加全局最小间隔：任意一个广告关闭后，minAdIntervalMs 内不再投放下一个广告/悬浮/弹幕/通知，
 * 避免「刚关一个就立刻弹下一个」。测试/预览入口可显式绕过。
 */
public final class AdSlotArbiter {
    /** 全局最小广告间隔，默认 60 秒；老板如有配置可外部化覆盖。 */
    public static final long DEFAULT_MIN_AD_INTERVAL_MS = 60_000L;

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
    /** 最近一次广告关闭时刻（markDismissed 写入），以及据此算出的下一个广告最早可投放时刻。 */
    private long lastDismissedAtMs = 0L;
    private long nextAdAllowedAtMs = 0L;
    private long minAdIntervalMs = DEFAULT_MIN_AD_INTERVAL_MS;

    public synchronized Result tryAcquire(Kind kind) {
        return tryAcquire(kind, System.currentTimeMillis(), false);
    }

    /** bypassCooldown 仅供「立即测试/预览」使用，真实投放一律走间隔门槛。 */
    public synchronized Result tryAcquire(Kind kind, boolean bypassCooldown) {
        return tryAcquire(kind, System.currentTimeMillis(), bypassCooldown);
    }

    /** 显式时间版本，供回归测试确定性覆盖间隔边界。 */
    public synchronized Result tryAcquire(Kind kind, long nowMs, boolean bypassCooldown) {
        if (kind == null || kind == Kind.NONE) return new Result(false, Kind.NONE);
        if (!bypassCooldown && nowMs < nextAdAllowedAtMs) return new Result(false, Kind.NONE);
        if (active == kind) return new Result(false, Kind.NONE);
        if (active != Kind.NONE && kind.rank <= active.rank) return new Result(false, Kind.NONE);
        final Kind evicted = active;
        active = kind;
        acquiredAtMs = nowMs;
        acquireCount += 1L;
        return new Result(true, evicted);
    }

    /** 广告被关闭（跳过/记住/关闭/详情/自动关闭）时调用，开启全局最小间隔。 */
    public synchronized void markDismissed() { markDismissed(System.currentTimeMillis()); }

    public synchronized void markDismissed(long nowMs) {
        lastDismissedAtMs = nowMs;
        nextAdAllowedAtMs = nowMs + minAdIntervalMs;
    }

    public synchronized boolean isWithinCooldown() { return isWithinCooldown(System.currentTimeMillis()); }

    public synchronized boolean isWithinCooldown(long nowMs) { return nowMs < nextAdAllowedAtMs; }

    /** 间隔可在配置外部化时覆盖；回归测试用短间隔加速。 */
    public synchronized void setMinAdIntervalMs(long ms) { minAdIntervalMs = Math.max(0L, ms); }

    public synchronized long minAdIntervalMs() { return minAdIntervalMs; }

    public synchronized long lastDismissedAtMs() { return lastDismissedAtMs; }

    public synchronized long nextAdAllowedAtMs() { return nextAdAllowedAtMs; }

    /** 仅服务销毁/重置使用，不清空互斥持有者。 */
    public synchronized void resetCooldown() {
        lastDismissedAtMs = 0L;
        nextAdAllowedAtMs = 0L;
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
