# Notatki prelegenta – „Kubernetes od zera”

Notatki do slajdów z `docs/prezentacja/index.html`. Numery odpowiadają licznikowi w prawym dolnym rogu
(i fragmentowi `#N` w adresie). Przy każdym slajdzie: **co powiedzieć**, czasem **demo** (co pokazać na żywo)
i **pytania** (czego spodziewać się od uczestników).

Orientacyjny czas: ~3–3,5 h z ćwiczeniami (teoria ~1 h, reszta to praca na klastrze).

---

## 1. Kubernetes od zera (tytuł)

- Przywitanie, krótko o sobie i o formule: to **warsztat**, nie wykład – każdy uczestnik przejdzie wszystkie
  etapy na własnym laptopie.
- Cel na dziś: wziąć zwykłą aplikację Spring Boot + Angular i krok po kroku doprowadzić ją do stanu,
  w którym działa w klastrze i jest dostępna z przeglądarki przez Ingress.
- Stos: Spring Boot 4, Angular, Docker, k3d (k3s), Traefik. Nie trzeba znać Kubernetesa – wystarczy
  podstawowa znajomość Dockera i terminala.
- Zapytaj salę: kto używał Dockera? kto widział `kubectl`? – pozwala dobrać tempo.

## 2. Agenda

- Siedem etapów, każdy dokłada **jeden obiekt Kubernetesa** do poprzedniego.
- Każdy etap ma własny branch `k8s/0X-…` – jeśli ktoś utknie, robi `git checkout` na kolejny branch
  i dalej idzie razem z grupą. Warto to podkreślić, bo zdejmuje stres.
- Kolejność nie jest przypadkowa: najpierw obraz (bez niego nie ma czego uruchomić), potem uruchomienie,
  konfiguracja, a na końcu ruch sieciowy od środka (Service) do zewnątrz (Ingress).

## 3. Nasza aplikacja: Pokédex

- Jedna aplikacja, jeden artefakt: **fat-jar**, w którym siedzi i backend (WebFlux), i zbudowany frontend
  Angulara serwowany jako zasoby statyczne.
- Brak bazy danych celowo – nie chcemy dziś rozmawiać o StatefulSetach i wolumenach trwałych.
  Dane pochodzą z publicznego PokéAPI przez `WebClient`.
- Ważne endpointy:
  - `/actuator/health/liveness` i `/readiness` – przydadzą się do probe'ów,
  - `/api/info` – endpoint dodany specjalnie na warsztat; pokaże nazwę Poda (hostname), wartości
    z ConfigMap i zamaskowany token z Secretu. Dzięki niemu każdy etap będzie „widać”.
- **Demo (opcjonalnie):** `./gradlew bootRun` i pokazanie aplikacji lokalnie, żeby wszyscy wiedzieli,
  co zaraz trafi do klastra.

## 4. Czym jest Kubernetes?

- Orkiestrator: bierze kontenery i dba o to, żeby działały na wielu maszynach – uruchamia, restartuje,
  skaluje, łączy siecią.
- Najważniejsza myśl całego warsztatu: **model deklaratywny**. Nie wydajemy poleceń „uruchom”,
  tylko opisujemy stan docelowy w YAML-u. Kontrolery w pętli (reconciliation loop) porównują stan
  pożądany z faktycznym i doprowadzają do zgodności.
- Analogia: termostat – ustawiasz 21°C, a nie „grzej przez 10 minut”.
- `kubectl apply -f` to polecenie, którego będziemy używać przez cały dzień – jest idempotentne,
  można je powtarzać.

## 5. Architektura klastra

- **Control plane** – „mózg”:
  - `kube-apiserver` – jedyne wejście; `kubectl` i wszystkie komponenty rozmawiają tylko z nim,
  - `etcd` – baza klucz-wartość ze stanem klastra (wszystkie nasze YAML-e lądują tutaj),
  - `scheduler` – decyduje, na którym węźle uruchomić Pod,
  - `controller-manager` – kontrolery (Deployment, ReplicaSet…) realizujące pętlę z poprzedniego slajdu.
- **Węzły (nodes)** – „mięśnie”: `kubelet` uruchamia Pody przez runtime (`containerd`),
  `kube-proxy` realizuje sieć Service'ów.
- W k3d wszystko to działa w kontenerach Dockera na naszym laptopie – ta sama architektura, tylko w miniaturze.

## 6. Środowisko warsztatu

- Wymagania: Docker, `kubectl`, `k3d`. k3d to k3s (lekka dystrybucja K8s) w Dockerze – w zestawie jest
  Traefik jako Ingress Controller, co wykorzystamy w etapie 7.
- Flaga `-p "8081:80@loadbalancer"` mapuje port 8081 laptopa na port 80 Traefika – zapamiętać,
  wróci na końcu.
- Etap 0 (branch `k8s/00-start`) – aplikacja jest już przygotowana do życia w kontenerze:
  health-checki z Actuatora, konfiguracja z env, graceful shutdown (Pod dostaje SIGTERM i ma
  dokończyć obsługę żądań).
- **Ćwiczenie:** wszyscy tworzą klaster i sprawdzają `kubectl get nodes`. Odczekać, aż każdy ma dwa węzły
  `Ready`. To dobry moment na rozwiązanie problemów ze środowiskiem.
- **Typowe problemy:** zajęty port 8081, za mało pamięci dla Dockera (zalecane ≥ 4 GB).

## 7. ETAP 1 – Dockerfile

- Przejście do pierwszego etapu: `git checkout k8s/01-dockerfile`.
- Zanim cokolwiek trafi do Kubernetesa, potrzebujemy obrazu kontenera.

## 8. Obraz → Kontener → Pod

- Trzy pojęcia, które często się mylą:
  - **obraz** – niezmienny szablon (jak klasa),
  - **kontener** – uruchomiona instancja (jak obiekt),
  - **Pod** – opakowanie Kubernetesa na 1..N kontenerów, które współdzielą IP i wolumeny.
- Najczęściej 1 Pod = 1 kontener aplikacji. Wiele kontenerów w Podzie to wzorce typu sidecar.
- Kluczowe: Kubernetes **nie wie nic o jarach i Javie** – uruchamia wyłącznie obrazy.
- Obraz musi trafić tam, skąd klaster go pobierze: normalnie rejestr (`docker push`), u nas na skróty
  `k3d image import`.

## 9. Dockerfile – build wieloetapowy

- Trzy etapy w jednym pliku:
  1. **frontend** – Node buduje Angulara do `src/main/resources/static`,
  2. **backend** – JDK + Gradle budują fat-jar, kopiując wynik frontendu z etapu 1,
  3. **runtime** – tylko JRE na Alpine i gotowy jar.
- Do finalnego obrazu nie trafia ani Node, ani Gradle, ani JDK – mniejszy obraz i mniejsza powierzchnia ataku.
- Zwróć uwagę na kolejność: najpierw `package.json` / pliki Gradle i pobranie zależności, dopiero potem
  kod źródłowy. Zmiana w kodzie nie unieważnia cache'u warstwy z zależnościami.
- `-x npmInstall -x buildFrontend` – w buildzie Gradle wyłączamy budowanie frontendu, bo zrobił to już etap 1.
- `USER 1000:1000` – aplikacja nie działa jako root.
- `MaxRAMPercentage=75` – JVM dobiera heap do limitu pamięci kontenera, a nie do RAM-u całej maszyny.

## 10. Budowanie i dobre praktyki

- **Ćwiczenie:** `docker build -t poke:1.0.0 .` (pierwszy build trwa kilka minut – dobry moment na pytania),
  potem `docker run` i `curl localhost:8080/api/info`.
- Na koniec `k3d image import poke:1.0.0 -c workshop` – bez tego klaster nie zobaczy obrazu.
  Dla kind/minikube są analogiczne polecenia (w komentarzach).
- Przejść przez listę dobrych praktyk; szczególnie:
  - `.dockerignore` – bez niego do kontekstu buildu leci `node_modules` i `.git` (setki MB),
  - konkretny tag zamiast `latest` – powtarzalność i możliwość rollbacku.
- **Pytanie:** „Czemu nie jib / buildpacks?” – można, ale Dockerfile jest najbardziej uniwersalny
  i dobrze pokazuje, co się dzieje.

## 11. ETAP 2 – Deployment

- `git checkout k8s/02-deployment`. Pojawiają się pierwsze manifesty: namespace i deployment.

## 12. Anatomia każdego manifestu

- Każdy obiekt K8s ma te same cztery sekcje: `apiVersion`, `kind`, `metadata`, `spec`.
  `status` wypełnia klaster – my go nie piszemy.
- Hierarchia: Deployment zarządza ReplicaSetem, ReplicaSet zarządza Podami. Nowa wersja szablonu
  = nowy ReplicaSet; stary zostaje (z 0 replik) – stąd możliwy rollback.
- Nazwy Podów: `<deployment>-<hash szablonu>-<losowy sufiks>`.
- Namespace – logiczna izolacja: nazwy, uprawnienia, limity. Bonus: sprzątanie całego warsztatu jednym
  `kubectl delete ns poke`.
- Wskazówka: `kubectl explain deployment.spec` – dokumentacja pól prosto z klastra.

## 13. deployment.yaml

- `replicas: 2` – chcemy dwie kopie.
- **Najważniejsze na tym slajdzie:** `selector.matchLabels` musi pasować do `template.metadata.labels`.
  Po etykietach Deployment wie, które Pody są „jego”. Tych samych etykiet użyje później Service.
- `RollingUpdate` z `maxSurge: 1, maxUnavailable: 0` – przy aktualizacji najpierw powstaje nowy Pod,
  stary znika dopiero, gdy nowy jest gotowy.
- `securityContext` – wymuszamy non-root także po stronie klastra (spójne z `USER 1000` w Dockerfile).
- `imagePullPolicy: IfNotPresent` – ważne przy imporcie obrazu; z `Always` klaster próbowałby go pobrać
  z Docker Hub i dostalibyśmy błąd.
- Prawa kolumna – zasoby i probe'y, omówione na następnym slajdzie.

## 14. Probe'y i zasoby

- Trzy probe'y, trzy różne pytania i trzy różne skutki:
  - **startup** – chroni wolno startującą aplikację (JVM!) przed zabiciem przez liveness;
    u nas do 60 s (30 × 2 s),
  - **liveness** – „czy proces się nie zawiesił?” → restart kontenera,
  - **readiness** – „czy może przyjmować ruch?” → Pod wypada z Service, ale **nie jest restartowany**.
- Częsty błąd: liveness sprawdzający zależności zewnętrzne (bazę, PokéAPI). Awaria PokéAPI
  zrestartowałaby wtedy wszystkie Pody – bez sensu.
- `requests` – rezerwacja, na jej podstawie scheduler wybiera węzeł. `limits.memory` – twardy limit,
  przekroczenie = `OOMKilled`.
- Celowo brak `limits.cpu` – limit CPU powoduje throttling, który szczególnie boli JVM przy starcie.
- `maxUnavailable: 0` + readiness = wdrożenie bez przestoju.

## 15. Uruchamiamy i eksperymentujemy

- **Ćwiczenie:** `apply` namespace i deploymentu, potem `kubectl get pods -n poke -w` i obserwujemy
  przejście `ContainerCreating → Running 0/1 → Running 1/1`. Wyjaśnić, że `0/1` to czekanie na readiness.
- `describe` – sekcja **Events** na dole to pierwsze miejsce do szukania przyczyn problemów.
- Eksperymenty (lewa → prawa kolumna):
  1. usuń Pod → Deployment od razu tworzy nowy (samonaprawianie),
  2. `scale --replicas=3` → trzeci Pod,
  3. zły obraz → nowy Pod w `ImagePullBackOff`, ale **stare Pody dalej działają** (efekt `maxUnavailable: 0`),
  4. `rollout undo` → powrót do poprzedniej wersji.
- Na koniec przypomnieć: zmiany imperatywne (`scale`, `set image`) zostaną nadpisane przez kolejne
  `kubectl apply` – źródłem prawdy jest YAML w repozytorium.

## 16. ETAP 3 – ConfigMap

- `git checkout k8s/03-configmap`. Wyciągamy konfigurację z obrazu.

## 17. Konfiguracja poza obrazem

- Zasada 12-factor: **ten sam obraz** na dev, test i prod – różni się tylko konfiguracja dostarczana z zewnątrz.
- Dwa sposoby użycia ConfigMap:
  1. pary klucz-wartość → zmienne środowiskowe (`poke-config`),
  2. cały plik → wolumen (`poke-config-files` z `application-k8s.yaml`).
- Spring Boot relaxed binding: `APP_WELCOME_MESSAGE` automatycznie mapuje się na `app.welcome-message` –
  nie trzeba żadnego kodu.
- Trik: `kubectl create cm … --dry-run=client -o yaml` generuje szkielet YAML-a, zamiast pisać go z pamięci.

## 18. Wpięcie ConfigMap w Deployment

- `envFrom.configMapRef` – wszystkie klucze ConfigMap jako zmienne naraz.
- `env` – pojedyncze zmienne: włączamy profil `k8s` i wskazujemy Springowi dodatkowy katalog z konfiguracją
  (`optional:` – brak katalogu nie wywali aplikacji).
- `volumes` + `volumeMounts` – ConfigMap pojawia się jako plik w `/config`.
- **Ćwiczenie:** apply, potem `exec … env` i `exec … cat` – sprawdzamy, że wartości dotarły.
  `curl` na `/api/info` pokazuje nowy `welcomeMessage`.
- **Ważna pułapka:** zmiana ConfigMap **nie restartuje Podów**. Zmienne środowiskowe są czytane tylko
  przy starcie → `kubectl rollout restart`. Pliki z wolumenu odświeżają się same (z opóźnieniem do ~1 min),
  ale aplikacja i tak musi je ponownie wczytać.
- **Demo:** zmień `APP_WELCOME_MESSAGE`, `apply`, pokaż że nic się nie zmieniło, potem `rollout restart`.

## 19. ETAP 4 – Secret

- `git checkout k8s/04-secret`. Dane wrażliwe: hasła, tokeny, certyfikaty.

## 20. Secret – dane wrażliwe

- Struktura jak ConfigMap. `stringData` pozwala pisać zwykły tekst, K8s sam zakoduje do base64 w `data`.
- Wpięcie przez `secretKeyRef` – pojedynczy klucz jako zmienna (można też `envFrom.secretRef` lub wolumen).
- **Najważniejsze zdanie:** base64 to **kodowanie, nie szyfrowanie**. Pokazać polecenie z `base64 -d` –
  każdy z dostępem do odczytu Secretów widzi wartość.
- Czym więc Secret różni się od ConfigMap? Osobne uprawnienia RBAC, montowanie w RAM (tmpfs),
  możliwość szyfrowania w etcd, specjalne typy (np. `kubernetes.io/tls`).

## 21. Sekrety w praktyce

- Plik `secret.yaml` w repo jest **tylko na potrzeby warsztatu** – w prawdziwym projekcie nigdy nie
  commitujemy prawdziwych sekretów.
- Opcje: tworzenie poza repo (`kubectl create secret … | kubectl apply -f -`), Sealed Secrets
  (zaszyfrowany Secret, który można commitować), External Secrets Operator (sekrety z Vaulta / AWS Secrets
  Manager), SOPS.
- **Ćwiczenie:** apply + `wget` na `/api/info` z wnętrza Poda – `apiTokenConfigured: true` i zamaskowany token.
- **Demo awarii:** usuń Secret i zrestartuj Deployment → nowe Pody w `CreateContainerConfigError`,
  stare dalej działają. Przywróć Secret.

## 22. ETAP 5 – Service

- `git checkout k8s/05-service`. Od tej chwili zajmujemy się ruchem sieciowym.

## 23. Problem: Pody są efemeryczne

- Pod może zniknąć w każdej chwili, a nowy ma nowe IP – nie można na tych adresach polegać.
- Service daje stałe wirtualne IP i nazwę DNS. W tym samym namespace wystarczy `poke`, z innego
  `poke.poke` lub pełna nazwa `poke.poke.svc.cluster.local`.
- Pody są wybierane **po etykietach**, nie po nazwach – tych samych, które ustawiliśmy w Deploymencie.
- Ruch trafia tylko do Podów `Ready` – tu widać sens readiness probe z etapu 2.
- Aktualna lista adresów Podów jest w EndpointSlice'ach.

## 24. service.yaml i typy Service

- `port: 80` – port, na którym słucha Service; `targetPort: http` – nazwany port kontenera (8080).
  Nazwany port pozwala zmienić numer w jednym miejscu.
- Typy:
  - `ClusterIP` – domyślny, tylko wewnątrz klastra – naszej aplikacji wystarczy, bo na zewnątrz
    wystawi ją Ingress,
  - `NodePort` – port wysoki na każdym węźle; raczej do testów,
  - `LoadBalancer` – zewnętrzne IP od chmury (w k3s – ServiceLB),
  - `ExternalName` – alias DNS, np. na zewnętrzną bazę.

## 25. Load balancing w praktyce

- **Ćwiczenie:** apply, potem tymczasowy Pod z `curl` (`--rm` – sam się usunie) odpytuje `http://poke`
  kilka razy. W odpowiedziach zmienia się `hostname` – ruch rozkłada się na Pody.
- Rozkład jest losowy (kube-proxy w trybie iptables), nie ściśle round-robin – stąd dwa razy z rzędu
  ten sam Pod.
- **Eksperyment:** w jednym terminalu `get endpointslices -w`, w drugim `scale --replicas=4` –
  nowe adresy pojawiają się dopiero, gdy Pody staną się Ready.

## 26. ETAP 6 – Port-forward i testy lokalne

- `git checkout k8s/06-port-forward`. Jak dostać się do aplikacji z laptopa, zanim mamy Ingress?

## 27. kubectl port-forward

- Tunel: localhost → `kubectl` → API server → kubelet → Pod. Działa nawet dla Service typu ClusterIP.
- Można forwardować do Service'u, Deploymentu albo konkretnego Poda.
- **Ćwiczenie:** w jednym terminalu port-forward, w drugim przeglądarka i Swagger UI.
- To narzędzie **deweloperskie**: tunel żyje tylko tak długo, jak działa polecenie, i przechodzi przez
  API server. Nie służy do udostępniania aplikacji użytkownikom.
- Ciekawostka: przez port-forward `hostname` się nie zmienia – nawet przy `svc/poke` tunel wybiera
  jeden Pod przy starcie, więc nie ma load balancingu.

## 28. Smoke test i debugowanie

- `smoke-test.sh` sprawdza kluczowe endpointy (health, frontend, API, 404 dla nieistniejącego Pokémona,
  Swagger) – ten sam skrypt użyjemy po Ingressie, zmieniając `BASE_URL`.
- Ścieżka debugowania: `get pods` → `describe` (Events!) → `logs` (`--previous` – logi poprzedniego,
  padniętego kontenera) → `get events`.
- Tabela najczęstszych statusów – warto ją mieć pod ręką; większość problemów na warsztatach to
  `ImagePullBackOff` (brak `k3d image import`) i `0/1 Running` (readiness).

## 29. ETAP 7 – Ingress + Traefik

- `git checkout k8s/07-ingress-traefik`. Ostatni krok – aplikacja dostępna z przeglądarki pod nazwą hosta.

## 30. Dlaczego Ingress?

- `LoadBalancer` na każdą aplikację = osobne publiczne IP (i koszt) na każdą, bez routingu po ścieżce czy hoście.
- **Ingress** to zbiór reguł HTTP (L7): host/ścieżka → Service, plus TLS, nagłówki, przekierowania.
  Jedno wejście dla wielu aplikacji.
- Sam obiekt Ingress nic nie robi – potrzebny jest **Ingress Controller**, który te reguły realizuje.
  U nas Traefik, który k3s instaluje domyślnie w `kube-system`.
- Przejść przez ścieżkę żądania na diagramie: port 8081 laptopa → loadbalancer k3d → Traefik →
  Service → Pody. `*.localhost` rozwiązuje się na 127.0.0.1 bez edycji `/etc/hosts`.

## 31. ingress.yaml + Middleware

- `ingressClassName: traefik` – który controller ma obsłużyć ten Ingress.
- Reguła: host `poke.localhost`, ścieżka `/` (Prefix) → Service `poke`, port `http`.
- Adnotacje Traefika: entrypoint `web` (port 80) i podpięcie Middleware. Format nazwy:
  `<namespace>-<nazwa>@kubernetescrd`.
- Middleware to CRD Traefika – tu dodaje nagłówki bezpieczeństwa i własny `X-Workshop`.
- **Ćwiczenie:** apply obu plików, `curl -i` – w nagłówkach odpowiedzi widać `X-Workshop`
  i `X-Frame-Options`. Otworzyć `http://poke.localhost:8081` w przeglądarce, odpalić smoke test.
- Zakomentowana sekcja `tls` – w produkcji podpinamy certyfikat (np. z cert-managera).

## 32. Wariant: IngressRoute (CRD Traefika)

- Alternatywa: własny zasób Traefika. Bardziej czytelna składnia reguł (`Host(...) && PathPrefix(...)`),
  middleware'y bez adnotacji, pełnia możliwości Traefika.
- Koszt: przywiązanie do jednego controllera. Standardowy Ingress przeniesiemy na nginx, HAProxy czy
  Ingress chmury.
- Warto wspomnieć o **Gateway API** – nowszym standardzie K8s, który łączy przenośność Ingressu
  z możliwościami takich CRD.
- Produkcja: Service Traefika typu LoadBalancer → publiczne IP → DNS → TLS z Let's Encrypt.

## 33. Całość – od Dockerfile do świata

- Podsumowanie wszystkiego na jednym obrazku – przejść po diagramie od lewej góry:
  obraz → klaster → Deployment z Podami (konfiguracja z ConfigMap i Secretu) → Service wybierający Pody
  po etykietach → dostęp przez port-forward (dev) lub Ingress (użytkownicy).
- Ostatnia linijka: cały stan aplikacji to katalog `k8s/` – odtworzenie od zera to dwa polecenia.
- **Demo (jeśli jest czas):** `kubectl delete ns poke`, a potem dwa `apply` – po minucie aplikacja działa ponownie.

## 34. Ściąga kubectl

- Slajd do zrobienia zdjęcia / zostawienia na ekranie w trakcie pytań.
- Wyróżnić dwa mniej znane, a bardzo przydatne:
  - `kubectl config set-context --current --namespace=poke` – koniec z dopisywaniem `-n poke`,
  - `kubectl diff -f k8s/` – podgląd zmian przed `apply`.

## 35. Co dalej?

- To, co dziś zrobiliśmy, to fundament. Naturalne kolejne kroki:
  - Kustomize / Helm – zamiast kopiować YAML-e na każde środowisko,
  - HPA, PodDisruptionBudget, anti-affinity – skalowanie i wysoka dostępność,
  - NetworkPolicy – domyślnie każdy Pod może rozmawiać z każdym,
  - cert-manager, GitOps (Argo CD / Flux), observability (Prometheus, Grafana, Loki),
  - rejestr obrazów i pipeline CI/CD zamiast ręcznego `image import`.
- Zaproponować jeden temat jako „pracę domową”, np. dopisanie HPA albo przerobienie manifestów na Kustomize.

## 36. Dzięki!

- Podziękowanie, czas na pytania.
- Przypomnieć sprzątanie: `kubectl delete ns poke` (zasoby aplikacji) i `k3d cluster delete workshop`
  (cały klaster – zwalnia RAM).
- Wskazać repozytorium i branche – można przejść warsztat jeszcze raz samodzielnie.
- Poprosić o feedback.
