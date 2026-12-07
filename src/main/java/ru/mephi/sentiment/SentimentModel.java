package ru.mephi.sentiment;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.core.io.ClassPathResource;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

@Component
final class SentimentModel {

    private static final Pattern WORD = Pattern.compile("[a-zа-яё]+");
    private static final String NEUTRAL = "neutral";
    private final Parameters parameters;

    SentimentModel(ObjectMapper mapper) throws IOException {
        try (var stream = new ClassPathResource("sentiment-model.json").getInputStream()) {
            parameters = mapper.readValue(stream, Parameters.class);
        }
    }

    String predict(String text) {
        double[] scores = parameters.logPriors().clone();
        boolean matched = false;
        for (String feature : features(text)) {
            double[] weights = parameters.logLikelihoods().get(feature);
            if (weights != null) {
                matched = true;
                for (int label = 0; label < scores.length; label++) {
                    scores[label] += weights[label];
                }
            }
        }
        if (!matched) {
            return NEUTRAL;
        }
        int best = 0;
        for (int label = 1; label < scores.length; label++) {
            if (scores[label] > scores[best]) {
                best = label;
            }
        }
        return parameters.labels().get(best);
    }

    private static List<String> features(String text) {
        var matcher = WORD.matcher(Normalizer.normalize(text, Normalizer.Form.NFC)
                .toLowerCase(Locale.ROOT));
        List<String> result = new ArrayList<>();
        String previous = null;
        while (matcher.find()) {
            String word = matcher.group();
            result.add(word);
            if (previous != null) {
                result.add(previous + " " + word);
            }
            previous = word;
        }
        return result;
    }

    record Parameters(List<String> labels, double[] logPriors, Map<String, double[]> logLikelihoods) {}
}
