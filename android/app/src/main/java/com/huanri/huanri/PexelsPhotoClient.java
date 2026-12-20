package com.huanri.huanri;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/** Small injectable HTTP boundary; no provider errors, URLs or keys are logged. */
public final class PexelsPhotoClient {
    public static final int SEARCH_BYTE_LIMIT = 256 * 1024;
    public static final int IMAGE_BYTE_LIMIT = 1024 * 1024;

    public enum Status { OK, RATE_LIMITED, FAILED }

    public interface Transport {
        Response get(URL url, String authorization, int byteLimit) throws Exception;
    }

    public static final class Response {
        public final int status;
        public final byte[] body;

        public Response(int status, byte[] body) {
            this.status = status;
            this.body = body == null ? new byte[0] : body;
        }
    }

    public static final class Result {
        public final Status status;
        public final byte[] body;

        private Result(Status status, byte[] body) {
            this.status = status;
            this.body = body;
        }
    }

    public Result search(String query, String apiKey, Transport transport) {
        if (query == null || query.trim().isEmpty()
                || apiKey == null || apiKey.trim().isEmpty()) {
            return failure();
        }
        try {
            String url = "https://api.pexels.com/v1/search?query="
                    + URLEncoder.encode(query, StandardCharsets.UTF_8.name())
                    + "&per_page=3&orientation=landscape";
            return request(new URL(url), apiKey, SEARCH_BYTE_LIMIT, transport);
        } catch (Exception ignored) {
            return failure();
        }
    }

    public Result download(String rawUrl, Transport transport) {
        if (!isImageUrl(rawUrl)) return failure();
        try {
            return request(new URL(rawUrl), null, IMAGE_BYTE_LIMIT, transport);
        } catch (Exception ignored) {
            return failure();
        }
    }

    private Result request(URL url, String key, int limit, Transport transport) {
        try {
            Response response = transport.get(url, key, limit);
            if (response.status == 429) return new Result(Status.RATE_LIMITED, new byte[0]);
            if (response.status != 200 || response.body.length == 0
                    || response.body.length > limit) return failure();
            return new Result(Status.OK, response.body);
        } catch (Exception ignored) {
            return failure();
        }
    }

    private Result failure() {
        return new Result(Status.FAILED, new byte[0]);
    }

    public static boolean isImageUrl(String rawUrl) {
        try {
            URL url = new URL(rawUrl);
            return "https".equals(url.getProtocol())
                    && "images.pexels.com".equals(url.getHost())
                    && url.getUserInfo() == null;
        } catch (Exception ignored) {
            return false;
        }
    }

    public static boolean isPhotoPage(String rawUrl) {
        try {
            URL url = new URL(rawUrl);
            return "https".equals(url.getProtocol())
                    && "www.pexels.com".equals(url.getHost())
                    && url.getUserInfo() == null;
        } catch (Exception ignored) {
            return false;
        }
    }

    /** Production transport: no redirects, bounded streams and five-second timeouts. */
    public static final class HttpTransport implements Transport {
        @Override
        public Response get(URL url, String authorization, int byteLimit) throws IOException {
            HttpURLConnection connection = (HttpURLConnection) url.openConnection();
            connection.setConnectTimeout(5000);
            connection.setReadTimeout(5000);
            connection.setInstanceFollowRedirects(false);
            if (authorization != null && !authorization.trim().isEmpty()) {
                connection.setRequestProperty("Authorization", authorization);
            }
            try {
                int status = connection.getResponseCode();
                if (status != 200) return new Response(status, new byte[0]);
                InputStream stream = connection.getInputStream();
                try {
                    return new Response(status, boundedRead(stream, byteLimit));
                } finally {
                    stream.close();
                }
            } finally {
                connection.disconnect();
            }
        }

        private static byte[] boundedRead(InputStream input, int limit) throws IOException {
            ByteArrayOutputStream output = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            while (output.size() <= limit) {
                int count = input.read(buffer, 0,
                        Math.min(buffer.length, limit + 1 - output.size()));
                if (count < 0) break;
                output.write(buffer, 0, count);
            }
            return output.toByteArray();
        }
    }
}
