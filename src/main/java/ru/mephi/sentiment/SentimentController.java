package ru.mephi.sentiment;

import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.MeterRegistry;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.Map;

@RestController
final class SentimentController {

    private static final int MAX_TEXT_LENGTH = 2_000;
    private final SentimentModel model;
    private final Map<String, Counter> predictions;
    private final String instance;

    SentimentController(SentimentModel model, MeterRegistry registry) {
        this.model = model;
        predictions = Map.of(
                "positive", predictionCounter(registry, "positive"),
                "negative", predictionCounter(registry, "negative"),
                "neutral", predictionCounter(registry, "neutral")
        );
        instance = instanceName();
    }

    @GetMapping("/api/sentiment")
    ResponseEntity<Map<String, String>> analyze(@RequestParam(name = "text", required = false) String text) {
        if (text == null || text.isBlank() || text.codePointCount(0, text.length()) > MAX_TEXT_LENGTH) {
            return ResponseEntity.status(HttpStatus.BAD_REQUEST)
                    .body(Map.of("error", "Provide text with 1 to 2000 Unicode code points"));
        }
        String label = model.predict(text);
        predictions.get(label).increment();
        return ResponseEntity.ok().header("X-Served-By", instance)
                .body(Map.of("sentiment", label));
    }

    private static Counter predictionCounter(MeterRegistry registry, String label) {
        return Counter.builder("sentiment.predictions")
                .description("Successful text classifications by predicted class")
                .tag("sentiment", label)
                .register(registry);
    }

    private static String instanceName() {
        String pod = System.getenv("POD_NAME");
        if (pod != null && !pod.isBlank()) {
            return pod;
        }
        try {
            return InetAddress.getLocalHost().getHostName();
        } catch (UnknownHostException ignored) {
            return "local";
        }
    }
}
