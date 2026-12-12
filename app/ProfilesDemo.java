// CloudWatch Profiles 検証用のサンプル HTTP サーバー（依存ライブラリなし、Java 21）
//
// エンドポイント
//   GET /api/report  CPU とメモリを使う処理。モードで実装が変わる
//   GET /api/wait    I/O 待ちを模した sleep（wall-clock で SLEEPING として見える）
//   GET /health      ヘルスチェック
//
// モード切り替え（再起動不要）
//   MODE_FILE（既定 /opt/profiles-demo/java/mode）の中身が "slow" なら非効率な実装、
//   それ以外は効率的な実装を使う。差分ビューで「問題期間」と「平常時」を比べるため。
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executors;
import java.util.concurrent.ThreadLocalRandom;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class ProfilesDemo {

    private static final Path MODE_FILE =
            Path.of(System.getenv().getOrDefault("MODE_FILE", "/opt/profiles-demo/java/mode"));
    private static final Pattern ORDER_LINE = Pattern.compile("order-(\\d+):(\\d+)");

    public static void main(String[] args) throws IOException {
        int port = Integer.parseInt(System.getenv().getOrDefault("PORT", "8080"));
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", port), 0);
        server.createContext("/api/report", ex -> respond(ex, report()));
        server.createContext("/api/wait", ex -> respond(ex, waitForBackend()));
        server.createContext("/health", ex -> respond(ex, "ok"));
        server.setExecutor(Executors.newFixedThreadPool(8));
        server.start();
        System.out.println("profiles-demo listening on 127.0.0.1:" + port);
    }

    static boolean slowMode() {
        try {
            return Files.readString(MODE_FILE).trim().equals("slow");
        } catch (IOException e) {
            return false;
        }
    }

    // ---- /api/report -------------------------------------------------------

    static String report() {
        List<String> lines = generateOrders(3_000);
        long total = slowMode() ? sumOrdersSlow(lines) : sumOrdersFast(lines);
        String csv = slowMode() ? buildCsvSlow(lines) : buildCsvFast(lines);
        return "total=" + total + " csvLength=" + csv.length();
    }

    static List<String> generateOrders(int n) {
        List<String> lines = new ArrayList<>(n);
        ThreadLocalRandom r = ThreadLocalRandom.current();
        for (int i = 0; i < n; i++) {
            lines.add("order-" + i + ":" + r.nextInt(1, 10_000));
        }
        return lines;
    }

    // 非効率：1行ごとに正規表現をコンパイルする
    static long sumOrdersSlow(List<String> lines) {
        long total = 0;
        for (String line : lines) {
            Matcher m = Pattern.compile("order-(\\d+):(\\d+)").matcher(line);
            if (m.matches()) total += Long.parseLong(m.group(2));
        }
        return total;
    }

    // 効率的：コンパイル済みの Pattern を使い回す
    static long sumOrdersFast(List<String> lines) {
        long total = 0;
        for (String line : lines) {
            Matcher m = ORDER_LINE.matcher(line);
            if (m.matches()) total += Long.parseLong(m.group(2));
        }
        return total;
    }

    // 非効率：String の + 連結でループ（大量のアロケーション）
    static String buildCsvSlow(List<String> lines) {
        String csv = "";
        for (String line : lines) {
            csv = csv + line.replace(':', ',') + "\n";
        }
        return csv;
    }

    // 効率的：StringBuilder を使う
    static String buildCsvFast(List<String> lines) {
        StringBuilder sb = new StringBuilder(lines.size() * 16);
        for (String line : lines) {
            sb.append(line.replace(':', ',')).append('\n');
        }
        return sb.toString();
    }

    // ---- /api/wait ---------------------------------------------------------

    static String waitForBackend() {
        try {
            Thread.sleep(ThreadLocalRandom.current().nextInt(50, 200)); // 外部 API 待ちのつもり
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
        return "waited";
    }

    // ---- helper ------------------------------------------------------------

    static void respond(HttpExchange ex, String body) throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        ex.sendResponseHeaders(200, bytes.length);
        try (OutputStream os = ex.getResponseBody()) {
            os.write(bytes);
        }
    }
}
