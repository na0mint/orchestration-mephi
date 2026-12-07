# Sentiment API в Kubernetes

Учебный проект по оркестрации контейнеров. Java 21 и Spring Boot 3.5.14 обслуживают русские и английские запросы к локальной модели тональности. Kubernetes конфигурирует три исходные реплики, маршрутизацию, балансировку и HPA. Prometheus собирает метрики Actuator, Grafana показывает трафик, задержку, классы, CPU, число реплик и состояние scrape.

## Что проверено

В изолированной среде проекта прошли пять тестов Spring MockMvc, сборка Maven, воспроизводимое обучение модели и локальный рендер обоих наборов YAML. Логи с командами находятся в [docs/evidence](docs/evidence/). Docker daemon и сетевые загрузки оказались недоступны, а локальные TCP-сокеты запрещены. Живой кластер, размер Linux-образа, срабатывание HPA и веб-интерфейсы мониторинга требуют запуска приведённых ниже сценариев на машине со штатным Docker. Отчёт и презентация находятся в [output](report/).

## 1. Модель и API

```bash
python3 model/train.py --check
mvn -B clean verify
java -jar target/sentiment.jar
```

Java нужна версии 21. Для запуска JAR сохраните рядом каталог `target/lib/`. Модель загружается из classpath при старте. Её параметры получаются из 144 размеченных синтетических фраз. Признаки — униграммы и биграммы, классификатор — мультиномиальный наивный Байес со сглаживанием Лапласа. Отдельный набор из 36 синтетических фраз дал 34 правильных ответа, macro-F1 = 0,944. Набор сбалансирован, содержит фразы на русском и английском. Оценка относится к этому набору. Для производственной оценки понадобятся реальные отзывы, в том числе с отрицанием, сарказмом и смешанной тональностью.

```bash
curl -i -G --data-urlencode 'text=hello' http://127.0.0.1:8080/api/sentiment
curl -fsS -G --data-urlencode 'text=ужасный сервис' http://127.0.0.1:8080/api/sentiment
curl -fsS http://127.0.0.1:8081/actuator/health/readiness
curl -fsS http://127.0.0.1:8081/actuator/prometheus |
  grep '^sentiment_predictions_total'
```

| Ввод | HTTP | Ответ |
| --- | --- | --- |
| `hello` | 200 | `{"sentiment":"positive"}` |
| `ужасный сервис` | 200 | `{"sentiment":"negative"}` |
| `qzxqzx 123` | 200 | `{"sentiment":"neutral"}` |
| Пустой, отсутствующий или длиннее 2 000 кодовых точек | 400 | `{"error":"Provide text with 1 to 2000 Unicode code points"}` |

Успешные ответы содержат заголовок `X-Served-By` с именем Pod. В метрики попадают три фиксированных класса. Содержимое текста в метриках отсутствует.

## 2. Minikube и Docker

На macOS установите и запустите [Docker Desktop](https://docs.docker.com/desktop/setup/install/mac-install/), затем установите CLI. На Linux с Docker Engine используйте [инструкции Minikube](https://minikube.sigs.k8s.io/docs/start/) для вашей архитектуры и [инструкции Helm](https://helm.sh/docs/intro/install/).

```bash
brew install minikube helm kubectl
docker version
minikube version
helm version --short
```

`deploy.sh` использует профиль `mephi-sentiment`, Kubernetes v1.34.3, два узла, 4 CPU и 8192 МБ по параметрам задания. Выделите Docker достаточно ресурсов, чтобы запустить оба узла и мониторинг. Параметр окружения `PROFILE` переопределяет профиль. Скрипты используют `minikube kubectl` версии кластера. Для ручных команд используйте `kubectl` с отклонением не более одной минорной версии. Если Minikube отклоняет объём памяти на учебной машине, запустите профиль вручную с доступным объёмом, зафиксируйте отличие и согласуйте команду запуска в `scripts/deploy.sh`.

```bash
mkdir -p .local
bash -o pipefail -c './scripts/deploy.sh 2>&1 | tee .local/04-deploy.log'
```

Сценарий включает Metrics Server, собирает Linux-образ, требует размер строго меньше 150 000 000 байт по `docker image inspect` и загружает его в Minikube. Многостадийный [Dockerfile](Dockerfile) оставляет внутри только базу Distroless CC на Debian 12, Java runtime от `jlink`, JAR и runtime-зависимости. Затем Helm устанавливает Traefik и kube-prometheus-stack. `kubectl apply -k` применяет ресурсы приложения и мониторинга. Повторный запуск возвращает исходное число реплик и перезапускает Pod для подхвата локального тега. Повторяйте развёртывание между нагрузочными прогонами.

Отдельная проверка API в Docker до Kubernetes:

```bash
docker build -t sentiment:1.0.0 .
docker image ls sentiment:1.0.0
docker image inspect sentiment:1.0.0 --format '{{.Os}}/{{.Architecture}} {{.Size}} bytes'
docker run --rm -p 127.0.0.1:8080:8080 -p 127.0.0.1:8081:8081 sentiment:1.0.0
```

## 3. Маршрутизация и наблюдаемость

```bash
bash -o pipefail -c './scripts/verify-cluster.sh 2>&1 | tee .local/05-verify.log'
```

Сценарий показывает узлы, Pod, Service, Ingress, HPA, EndpointSlice и проверяет манифесты через серверный dry-run. Он проверяет Ingress, распределение 60 HTTP-запросов между Pod, доступность минимум трёх целей Prometheus и наличие шести панелей в Grafana.

Для демонстрации в браузере откройте по одному port-forward в отдельных терминалах:

```bash
kubectl --context mephi-sentiment -n ingress port-forward svc/traefik 18080:80
kubectl --context mephi-sentiment -n monitoring port-forward svc/prometheus-kube-prometheus-prometheus 19090:9090
kubectl --context mephi-sentiment -n monitoring port-forward svc/prometheus-grafana 13000:80
```

- Ingress: `curl -i -H 'Host: sentiment.local' 'http://127.0.0.1:18080/api/sentiment?text=hello'`.
- Prometheus: [Targets](http://127.0.0.1:19090/targets). Фильтр `service="sentiment-metrics"`. В Graph выполните `up{namespace="sentiment",service="sentiment-metrics"}`.
- Grafana: [Sentiment API · Kubernetes](http://127.0.0.1:13000/d/sentiment-overview). Имя и пароль предоставляет Secret `prometheus-grafana` в namespace `monitoring`. Получите пароль отдельно от записи экрана.

```bash
kubectl --context mephi-sentiment -n monitoring get secret prometheus-grafana \
  -o jsonpath='{.data.admin-password}' | base64 -d
```

LoadBalancer проверяется отдельно. `minikube -p mephi-sentiment tunnel` оставьте в отдельном терминале и дождитесь заполнения `EXTERNAL-IP`. Используйте адрес из `kubectl --context mephi-sentiment -n sentiment get svc sentiment`. Port-forward выше проходит через контроллер Ingress. Маршрут LoadBalancer проходит через туннель. Подробнее о механизме в [документации Minikube](https://minikube.sigs.k8s.io/docs/handbook/accessing/).

## 4. Автомасштабирование

HPA использует среднее потребление CPU относительно `requests.cpu: 100m`. Цель 60% соответствует 60 mCPU на Pod. Диапазон 3–9 реплик и окно стабилизации уменьшения 90 секунд. Источник сигнала — Metrics Server. Метрики Prometheus используются для наблюдения.

```bash
bash -o pipefail -c './scripts/demo-scale.sh 2>&1 | tee .local/06-scale.log'
```

Job запускает два клиента по 16 потоков на 150 секунд. Они направляют запросы в кластерный DNS сервиса и печатают итоговый счётчик статусов и `X-Served-By`. Проверка завершится успешно, если наблюдалось более трёх реплик и после окончания нагрузки HPA вернул три. Подбирайте нагрузку по `kubectl top pod` и фактическому CPU. Между прогонами дождитесь TTL предыдущего Job или удалите завершённый Job `sentiment-load` в namespace `sentiment`.

Для доказательств сохраните скриншоты версий и двух Ready-узлов, размера образа, HTTP-ответов, трёх Pod, целей Prometheus, Grafana под нагрузкой и последовательности HPA. Лог `06-scale.log` фиксирует время, число реплик, события HPA и итоги HTTP. Снимки работавшего кластера можно добавить в приложение отчёта после прогона.

## Карта проекта

| Файлы | Содержание |
| --- | --- |
| [src/main](src/main), [src/test](src/test) | Приложение, встроенная модель и проверки REST/Actuator |
| [model](model) | Обучающий и контрольный наборы, обучающий скрипт |
| [Dockerfile](Dockerfile), [pom.xml](pom.xml) | Сборка приложения и контейнера |
| [k8s](k8s) | Deployment, Service, Ingress, HPA, конфигурация Traefik и Job |
| [monitoring](monitoring) | Helm values, ServiceMonitor и JSON панели Grafana |
| [scripts](scripts) | Проверки, запуск кластера, нагрузочный эксперимент |
| [docs/evidence](docs/evidence) | Фактические логи локальной среды |
| [output](report) | Отчёт, презентация и переносимая история Git |

Если проект поставляется архивом Git `sentiment.bundle`, разверните историю командой `git clone sentiment.bundle sentiment-project`. Публикация в выбранном GitHub/GitLab требует доступного удалённого репозитория.
