package com.huanri.huanri;

import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

/** Conservative, deterministic vocabulary policy. It never rewrites card text. */
public final class VocabularyPhotoPolicy {
    private VocabularyPhotoPolicy() {}

    private static final class Meaning {
        final String chinese;
        final String englishClue;

        Meaning(String chinese, String englishClue) {
            this.chinese = chinese;
            this.englishClue = englishClue;
        }
    }

    private static final Map<String, Meaning> CONCRETE_WORDS = new HashMap<>();

    static {
        add("apple", "苹果", "fruit");
        add("bird", "鸟", "animal");
        add("book", "书", "book");
        add("bread", "面包", "food");
        add("bridge", "桥", "architecture");
        add("butterfly", "蝴蝶", "insect");
        add("camera", "相机", "photography");
        add("car", "汽车", "vehicle");
        add("cat", "猫", "animal");
        add("chair", "椅", "furniture");
        add("coffee", "咖啡", "drink");
        add("computer", "电脑", "computer");
        add("dog", "狗", "animal");
        add("elephant", "象", "animal");
        add("flower", "花", "plant");
        add("guitar", "吉他", "instrument");
        add("horse", "马", "animal");
        add("house", "房屋", "building");
        add("moon", "月亮", "sky");
        add("mountain", "山", "landscape");
        add("ocean", "海", "seascape");
        add("phone", "手机", "phone");
        add("river", "河", "landscape");
        add("tree", "树", "plant");
    }

    private static void add(String word, String chinese, String clue) {
        CONCRETE_WORDS.put(word, new Meaning(chinese, clue));
    }

    /**
     * Returns only the matched English word and a fixed English meaning clue.
     * The body is used solely for the local match and is never part of the result.
     */
    public static String query(String content) {
        if (content == null || content.isEmpty()) return null;
        String[] lines = content.replace("\r\n", "\n").split("\n", -1);
        String word = null;
        StringBuilder meanings = new StringBuilder();
        for (String line : lines) {
            String trimmed = line.trim();
            if (trimmed.isEmpty()) continue;
            if (word == null) {
                word = trimmed.replaceFirst("^#{1,6}\\s+", "")
                        .trim().toLowerCase(Locale.US);
            } else {
                meanings.append(line).append('\n');
            }
        }
        if (word == null || !word.matches("[a-z]{2,24}")) return null;
        Meaning meaning = CONCRETE_WORDS.get(word);
        if (meaning == null || !meanings.toString().contains(meaning.chinese)) return null;
        return word + " " + meaning.englishClue;
    }

    public static boolean altMatches(String alt, String query) {
        if (alt == null || query == null || query.isEmpty()) return false;
        String word = query.split(" ", 2)[0];
        if (!word.matches("[a-z]{2,24}")) return false;
        return Pattern.compile("(^|[^a-z])" + Pattern.quote(word) + "($|[^a-z])",
                Pattern.CASE_INSENSITIVE).matcher(alt).find();
    }

    /** App-level limits are deliberately below Pexels' published defaults. */
    public static boolean withinBudget(
            long now,
            long blockedUntil,
            long retryAfter,
            int hourCount,
            int dayCount,
            int pendingCount) {
        return now >= blockedUntil && now >= retryAfter
                && hourCount < 10 && dayCount < 30 && pendingCount < 3;
    }
}
