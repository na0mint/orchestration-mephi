package ru.mephi.sentiment;

import io.micrometer.prometheusmetrics.PrometheusMeterRegistry;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.actuate.observability.AutoConfigureObservability;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.web.servlet.MockMvc;

import java.nio.file.Files;
import java.nio.file.Path;

import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.not;
import static org.hamcrest.Matchers.isEmptyString;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = "management.server.port=8080")
@AutoConfigureMockMvc
@AutoConfigureObservability
class SentimentApiTest {

    @Autowired MockMvc mvc;
    @Autowired SentimentModel model;
    @Autowired PrometheusMeterRegistry metrics;

    @Test
    void classifiesProjectExampleAndIdentifiesInstance() throws Exception {
        mvc.perform(get("/api/sentiment").param("text", "hello"))
                .andExpect(status().isOk())
                .andExpect(header().string("X-Served-By", not(isEmptyString())))
                .andExpect(jsonPath("$.sentiment").value("positive"))
                .andDo(result -> {
                    if (Boolean.getBoolean("sentiment.evidence")) {
                        var response = result.getResponse();
                        System.out.printf("MockMvc GET /api/sentiment?text=hello -> HTTP %d %s%n",
                                response.getStatus(), response.getContentAsString());
                    }
                });
    }

    @Test
    void recognizesNegativeAndNeutral() throws Exception {
        mvc.perform(get("/api/sentiment").param("text", "ужасный сервис и долгая доставка"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.sentiment").value("negative"));
        mvc.perform(get("/api/sentiment").param("text", "qzxqzx 123"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.sentiment").value("neutral"));
    }

    @Test
    void rejectsMissingBlankAndOversizeText() throws Exception {
        mvc.perform(get("/api/sentiment"))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.error").exists());
        mvc.perform(get("/api/sentiment").param("text", "   "))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/sentiment").param("text", "я".repeat(2001)))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/sentiment").param("text", "я".repeat(2000)))
                .andExpect(status().isOk());
    }

    @Test
    void exposesPredictionCounterToPrometheus() throws Exception {
        var counter = metrics.get("sentiment.predictions").tag("sentiment", "positive").counter();
        var before = counter.count();
        mvc.perform(get("/api/sentiment").param("text", "hello"))
                .andExpect(status().isOk());
        assertTrue(counter.count() > before);
        mvc.perform(get("/actuator/prometheus"))
                .andExpect(status().isOk())
                .andExpect(content().string(containsString("sentiment_predictions_total")))
                .andExpect(content().string(containsString("http_server_requests_seconds_bucket")))
                .andDo(result -> {
                    if (Boolean.getBoolean("sentiment.evidence")) {
                        var response = result.getResponse();
                        System.out.printf("MockMvc GET /actuator/prometheus -> HTTP %d%n", response.getStatus());
                        try (var lines = response.getContentAsString().lines()) {
                            lines.filter(line -> line.startsWith("sentiment_predictions_total")).forEach(System.out::println);
                        }
                    }
                });
        mvc.perform(get("/actuator/health/readiness"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("UP"));
    }

    @Test
    void modelMeetsMinimumSyntheticHoldoutAccuracy() throws Exception {
        var rows = Files.readAllLines(Path.of("model/eval.tsv"));
        long correct = rows.stream().filter(row -> {
            String[] example = row.split("\t", 2);
            return model.predict(example[1]).equals(example[0]);
        }).count();
        assertTrue(correct >= 32, () -> "Expected >=32/36 correct, got " + correct);
    }
}
