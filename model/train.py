#!/usr/bin/env python3
"""Train and evaluate the frozen multinomial Naive Bayes classifier."""
import argparse
from collections import Counter
import json
import math
from pathlib import Path
import re
import unicodedata

ROOT = Path(__file__).resolve().parents[1]
MODEL = ROOT / "src/main/resources/sentiment-model.json"
LABELS = ["neutral", "negative", "positive"]
WORD = re.compile(r"[a-zа-яё]+")


def features(text):
    words = WORD.findall(unicodedata.normalize("NFC", text).lower())
    result = []
    for index, word in enumerate(words):
        result.append(word)
        if index:
            result.append(f"{words[index - 1]} {word}")
    return result


def read_rows(name):
    lines = (ROOT / "model" / name).read_text(encoding="utf-8").splitlines()
    rows = [tuple(line.split("\t", 1)) for line in lines]
    for label, sentence in rows:
        if label not in LABELS or not features(sentence):
            raise ValueError(f"{name}: invalid example {label!r}, {sentence!r}")
    return rows


def train(rows):
    counts = {label: Counter() for label in LABELS}
    documents = Counter(label for label, _ in rows)
    for label, sentence in rows:
        counts[label].update(features(sentence))

    vocabulary = sorted(set().union(*(counts[label] for label in LABELS)))
    totals = [sum(counts[label].values()) + len(vocabulary) for label in LABELS]
    return {
        "labels": LABELS,
        "logPriors": [round(math.log(documents[label] / len(rows)), 12) for label in LABELS],
        "logLikelihoods": {
            word: [round(math.log((counts[label][word] + 1) / total), 12)
                   for label, total in zip(LABELS, totals)]
            for word in vocabulary
        },
    }


def predict(model, sentence):
    scores = list(model["logPriors"])
    matched = False
    for word in features(sentence):
        weights = model["logLikelihoods"].get(word)
        if weights is not None:
            matched = True
            scores = [score + weight for score, weight in zip(scores, weights)]
    return LABELS[max(range(len(scores)), key=scores.__getitem__)] if matched else "neutral"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify the committed model")
    args = parser.parse_args()
    training, evaluation = read_rows("train.tsv"), read_rows("eval.tsv")
    training_texts = {row[1].casefold() for row in training}
    evaluation_texts = {row[1].casefold() for row in evaluation}
    if training_texts & evaluation_texts:
        raise ValueError("An evaluation sentence also occurs in the training data")
    model = train(training)
    serialized = json.dumps(model, ensure_ascii=False, indent=None) + "\n"
    if args.check:
        if MODEL.read_text(encoding="utf-8") != serialized:
            raise SystemExit("Committed model differs. Run python3 model/train.py")
    else:
        MODEL.write_text(serialized, encoding="utf-8")

    matrix = Counter((label, predict(model, text)) for label, text in evaluation)
    correct = sum(matrix[label, label] for label in LABELS)
    f1 = []
    print(f"Training: {len(training)} samples, {len(model['logLikelihoods'])} features")
    print(f"Evaluation: {len(evaluation)} examples (synthetic holdout)")
    print("actual / predicted  " + "  ".join(LABELS))
    for label in LABELS:
        predicted = sum(matrix[actual, label] for actual in LABELS)
        actual = sum(matrix[label, prediction] for prediction in LABELS)
        f1.append(2 * matrix[label, label] / (predicted + actual))
        print(f"{label:18}  " + "  ".join(f"{matrix[label, p]:8}" for p in LABELS))
    print(f"Accuracy: {correct}/{len(evaluation)} = {correct / len(evaluation):.3f}")
    print(f"Macro F1: {sum(f1) / len(f1):.3f}")


if __name__ == "__main__":
    main()
