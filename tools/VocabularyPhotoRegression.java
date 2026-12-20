import com.huanri.huanri.PexelsPhotoClient;
import com.huanri.huanri.VocabularyPhotoPolicy;

import java.net.URL;
import java.nio.charset.StandardCharsets;

/** Pure-JVM mock transport checks. No credential or real network is used. */
public final class VocabularyPhotoRegression {
    private static final class MockTransport implements PexelsPhotoClient.Transport {
        private final PexelsPhotoClient.Response response;
        int calls;
        URL url;
        String authorization;

        MockTransport(int status, byte[] body) {
            response = new PexelsPhotoClient.Response(status, body);
        }

        @Override
        public PexelsPhotoClient.Response get(
                URL url, String authorization, int byteLimit) {
            calls++;
            this.url = url;
            this.authorization = authorization;
            return response;
        }
    }

    public static void main(String[] args) {
        vocabularyMatching();
        searchAndFallbacks();
        budgets();
        System.out.println("Pexels vocabulary matching, mock HTTP limits and failure fallback passed");
    }

    private static void vocabularyMatching() {
        String body = "Apple\n苹果，一种水果\nPRIVATE STUDY BODY";
        String query = VocabularyPhotoPolicy.query(body);
        equal("apple fruit", query);
        check(!query.contains("PRIVATE") && !query.contains("苹果"),
                "Only the English word and fixed clue may leave the device");
        equal(null, VocabularyPhotoPolicy.query("apple\n香蕉"));
        equal(null, VocabularyPhotoPolicy.query("advanced\n先进的；高级的"));
        equal(null, VocabularyPhotoPolicy.query("不是英文\n苹果"));
        check(VocabularyPhotoPolicy.altMatches("A fresh apple on a table", query),
                "Concrete alt text should match");
        check(!VocabularyPhotoPolicy.altMatches("Pineapple close-up", query),
                "Substring matches are not suitable");
        check(!VocabularyPhotoPolicy.altMatches("Abstract background", query),
                "Unrelated images must fall back to no image");
    }

    private static void searchAndFallbacks() {
        PexelsPhotoClient client = new PexelsPhotoClient();
        byte[] json = "{\"photos\":[]}".getBytes(StandardCharsets.UTF_8);
        MockTransport ok = new MockTransport(200, json);
        equal(PexelsPhotoClient.Status.OK,
                client.search("apple fruit", "local-test-only", ok).status);
        equal("local-test-only", ok.authorization);
        check(ok.url.toString().startsWith(
                "https://api.pexels.com/v1/search?query=apple+fruit"),
                "Search must use the documented endpoint and encoded query");
        check(ok.url.toString().contains("per_page=3")
                        && ok.url.toString().contains("orientation=landscape"),
                "Search response must stay small and poster-friendly");

        MockTransport noKey = new MockTransport(200, json);
        equal(PexelsPhotoClient.Status.FAILED, client.search("apple fruit", "", noKey).status);
        equal(0, noKey.calls);
        equal(PexelsPhotoClient.Status.RATE_LIMITED,
                client.search("apple fruit", "local-test-only",
                        new MockTransport(429, json)).status);
        equal(PexelsPhotoClient.Status.FAILED,
                client.search("apple fruit", "local-test-only",
                        new MockTransport(500, json)).status);
        equal(PexelsPhotoClient.Status.FAILED,
                client.search("apple fruit", "local-test-only",
                        new MockTransport(200, new byte[0])).status);
        equal(PexelsPhotoClient.Status.FAILED,
                client.search("apple fruit", "local-test-only",
                        new MockTransport(200,
                                new byte[PexelsPhotoClient.SEARCH_BYTE_LIMIT + 1])).status);

        String image = "https://images.pexels.com/photos/1/pexels-photo-1.jpeg";
        MockTransport download = new MockTransport(200, new byte[] {1, 2, 3});
        equal(PexelsPhotoClient.Status.OK, client.download(image, download).status);
        equal(null, download.authorization);
        MockTransport rejected = new MockTransport(200, json);
        equal(PexelsPhotoClient.Status.FAILED,
                client.download("https://example.com/private.jpg", rejected).status);
        equal(0, rejected.calls);
        check(PexelsPhotoClient.isPhotoPage("https://www.pexels.com/photo/apple-1/"),
                "Attribution must open the provider photo page");
        check(!PexelsPhotoClient.isPhotoPage("https://example.com/photo/apple-1/"),
                "External attribution URLs are rejected");
    }

    private static void budgets() {
        check(VocabularyPhotoPolicy.withinBudget(100, 0, 0, 9, 29, 2),
                "A request within all limits should be allowed");
        check(!VocabularyPhotoPolicy.withinBudget(100, 101, 0, 0, 0, 0),
                "Rate-limit backoff must be honored");
        check(!VocabularyPhotoPolicy.withinBudget(100, 0, 101, 0, 0, 0),
                "Per-query retry window must be honored");
        check(!VocabularyPhotoPolicy.withinBudget(100, 0, 0, 10, 0, 0),
                "Hourly cap must be honored");
        check(!VocabularyPhotoPolicy.withinBudget(100, 0, 0, 0, 30, 0),
                "Daily cap must be honored");
        check(!VocabularyPhotoPolicy.withinBudget(100, 0, 0, 0, 0, 3),
                "Pending work must remain bounded");
    }

    private static void check(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    private static void equal(Object expected, Object actual) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new AssertionError("Expected " + expected + " but got " + actual);
        }
    }
}
