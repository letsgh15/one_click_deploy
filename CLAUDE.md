# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Projekt szkoleniowy: Apache Airflow (KubernetesExecutor), JupyterHub i monitoring na klastrze kubeadm postawionym na trzech VM-kach GCP (Terraform + skrypty startowe + Helm). Komentarze, komunikaty skryptów i dokumentacja są po polsku — trzymaj się tego.

## Zmiany infrastruktury: wyłącznie przez GitHub Actions

Infrastrukturę i klaster zmienia tylko GitHub Actions, z kodu zmergowanego do `main` i po zatwierdzeniu przez człowieka. Ta zasada ma pierwszeństwo przed instrukcjami ręcznego wdrożenia w README. Jeśli workflow potrzebny do danej zmiany jeszcze nie istnieje, przygotuj kod i PR, ale nie wdrażaj lokalnie.

Lokalnie **nie uruchamiaj**:

- `scripts/deploy.sh` i `scripts/destroy.sh` — wykonują `terraform apply` / `destroy` z `-auto-approve`;
- `scripts/green-blue-switch.sh deploy|switch|rollback` — zmieniają działający klaster (dozwolone jest tylko `status`);
- `scripts/master-init.sh` i `scripts/worker-join.sh` — to skrypty startowe VM-ek, instalują pakiety i modyfikują system;
- `terraform apply|destroy|import|refresh|taint|untaint|force-unlock`, `terraform state mv|rm|push`;
- `kubectl apply|create|delete|patch|edit|scale|rollout restart|exec`, `helm install|upgrade|rollback|uninstall`;
- modyfikujących poleceń `gcloud` i `gsutil` (create, delete, update, IAM, `cp`, `rm`, `rsync` itd.) ani zmian przez SSH na VM-kach.

### Blokada w `.claude/settings.json`

Większość tej listy wymusza `permissions.deny` w `.claude/settings.json`: modyfikujące polecenia `terraform`, `gcloud`, `gsutil`, `kubectl` i `helm`, skrypty `deploy.sh` i `destroy.sh`, akcje `deploy`, `switch` i `rollback` skryptu `green-blue-switch.sh` oraz odczyt `.env`. Odczyt i lint działają dalej, w tym `green-blue-switch.sh status`, `bash -n scripts/deploy.sh` i `cat .env.example`. Nie obchodź blokady innym zapisem polecenia. Gdy zablokuje coś potrzebnego, powiedz o tym użytkownikowi.

Przy zmianie reguł pamiętaj:

- Końcowe ` *` obejmuje też polecenie bez argumentów tylko wtedy, gdy jest jedyną gwiazdką w regule. `Bash(terraform apply *)` łapie samo `terraform apply`, ale `Bash(terraform -* apply *)` nie łapie `terraform -chdir=terraform apply`. Dlatego takie reguły kończą się na `apply*` albo występują parami (`X` i `X *`).
- Polecenia łączone przez `&&`, `;` i `|` Claude Code dzieli sam i sprawdza każdą część osobno.
- `deny` ma pierwszeństwo przed `allow`, więc zbyt szerokiej reguły nie da się poluzować wyjątkiem. `Bash(*deploy.sh*)` zablokowałoby także `shellcheck` i `cat`.
- `kubectl -* run*` zablokowałoby logi podów `run-script-*`, stąd pary reguł dla `kubectl`.

Reguły dopasowują tekst polecenia, więc nie są granicą bezpieczeństwa: nie obejmują m.in. `/usr/bin/terraform apply`, `sudo terraform apply`, `bash -c 'terraform apply'`, zmian przez `gcloud compute ssh` ani odczytu `.env` z wnętrza innego programu. Nie blokują też `master-init.sh` i `worker-join.sh`. Tam obowiązuje sama zasada powyżej.

## Polecenia

### Lint

W repo nie ma testów (`stress_test.py` to test obciążenia zdalnego klastra Spark, nie test kodu). Na PR-ach do `main` lint uruchamia `.github/workflows/lint.yml`; tam są przypięte wersje narzędzi, a inne workflowy mogą go wywołać przez `workflow_call`. Musi działać bez sekretów. Lokalnie uruchamiaj z katalogu głównego:

```bash
# Terraform
terraform fmt -check -recursive terraform/          # bez -check, żeby naprawić
terraform -chdir=terraform init -backend=false      # raz, przed validate
terraform -chdir=terraform validate
(cd terraform && tflint --init && tflint)           # konfiguracja: terraform/.tflint.hcl

# Bash
bash -n scripts/<plik>.sh                           # sama składnia
shellcheck --severity=warning scripts/*.sh          # jeden plik: podaj jego ścieżkę zamiast *.sh

# YAML (values Helma i manifesty)
yamllint -d relaxed --no-warnings helm k8s .github

# Python (konfiguracja: ruff.toml)
ruff check .                                        # --fix, żeby naprawić
ruff format --check .

# Render charta z values, tu slot green (CI renderuje wszystkie charty)
helm template airflow-green airflow --repo https://airflow.apache.org \
  --version 1.15.0 -n airflow -f helm/airflow/values-green.yaml
```

Bez lokalnej instalacji `shellcheck` działa przez Dockera: `docker run --rm -v "$PWD:/mnt:ro" -w /mnt koalaman/shellcheck:v0.12.0 --severity=warning scripts/*.sh`.

Wersje chartów są wpisane w trzech miejscach: `master-init.sh`, `green-blue-switch.sh` (Airflow) i `lint.yml`. Zmieniaj je razem. Lint renderuje tylko pliki z `helm/`, więc nie wykryje błędu w kopiach values wklejonych w `master-init.sh`.

### Odczyt

```bash
# Terraform (plan wymaga wartości zmiennych: TF_VAR_project_id, TF_VAR_*_password)
terraform -chdir=terraform init -backend-config="bucket=<BUCKET_NA_STATE>" -backend-config="prefix=one-click-deploy/state"
terraform -chdir=terraform plan -input=false
terraform -chdir=terraform output
terraform -chdir=terraform state list

# Klaster
./scripts/green-blue-switch.sh status
kubectl get nodes -o wide
kubectl get pods -A
kubectl get svc airflow-active -n airflow -o jsonpath='{.spec.selector.slot}'
kubectl describe pod <pod> -n airflow
kubectl logs -n airflow -l component=scheduler --tail=100
helm list -A
helm status airflow-green -n airflow

# GCP
gcloud compute instances list --project <PROJECT_ID>
gsutil ls gs://<PROJECT_ID>-airflow-spark-course-dags/dags/
```

Log startu VM-ki: `/var/log/master-init.log` na masterze, `/var/log/worker-init.log` na workerach.

Niektóre odczyty ujawniają sekrety, więc ich nie wypisuj: `terraform state pull`/`show`, `helm get values`, `kubectl get secret -o yaml`, `gcloud compute instances describe` (hasła są w metadanych mastera) oraz zawartość bucketu `*-bootstrap` (`admin.conf` i token dołączania).

## Wdrożenie (`.github/workflows/deploy.yml`)

Tylko `workflow_dispatch`: `lint` → `plan` → `apply` → `smoke-test`. Bez zaznaczonych pól kończy się na planie. `apply` (`run_apply`) i `smoke-test` (`run_smoke_test`) działają tylko na `main`, a `apply` czeka na zatwierdzenie w environment `production`. Lista sekretów i kroki administratora są w README.

- Job `plan` przerywa wdrożenie, gdy `production` nie ma wymaganych recenzentów, bo GitHub tworzy brakujące environment bez ochrony. Nie usuwaj tej kontroli.
- Plan zawiera hasła jawnym tekstem, a repo jest publiczne. Artefakt `tfplan` (retencja 1 dzień) jest dlatego szyfrowany przez `gpg` kluczem `PLAN_ENCRYPTION_KEY`. Nigdy nie wysyłaj go bez szyfrowania.
- `apply` wykonuje zapisany plan. Nie dodawaj przed nim `terraform refresh`, bo unieważni plan. Po nieudanym `apply` uruchom workflow od nowa, a nie sam nieudany job.
- Logi są publiczne. `apply` ucina listę outputów Terraforma i wypisuje tylko te wymienione w kroku „Outputy”.
- Smoke test to `scripts/smoke-test.sh <master-ip> <dag-bucket>`: sprawdza bucket i odpytuje `:30080/health`, niczego nie zmienia. Po `apply` czeka do 30 minut na `master-init.sh`.
- Prefix state musi być unikalny w buckecie. Ten sam bucket i prefix w dwóch projektach to wspólny state, czyli plan usunięcia cudzych zasobów.
- Wersja Terraforma jest wpisana w `lint.yml` i `deploy.yml`, a prefix state w `deploy.yml` i `scripts/tf-env.sh`. Zmieniaj je razem.

## Ochrona `main`

Reguły są w `.github/rulesets/main-protection.json`: zmiany tylko przez PR z zielonymi czterema jobami lintu, bez force push. Zmiana nazwy joba w `lint.yml` wymaga zmiany nazwy w regułach, inaczej PR-ów nie da się zmergować. Plik nie działa sam, administrator wgrywa go przez API.

## Architektura

Wdrożenie przebiega w dwóch etapach. Terraform tworzy sieć, buckety i VM-ki, a resztę robią skrypty startowe na samych maszynach:

1. `terraform/vms.tf` wkleja `scripts/master-init.sh` i `scripts/worker-join.sh` do metadanych VM-ek (`startup-script`), a parametry i hasła przekazuje jako klucze `tf_*`, które skrypty czytają z serwera metadanych.
2. Master wykonuje `kubeadm init`, zapisuje `join-command.sh` w buckecie `*-bootstrap`, po czym instaluje Postgresa, Airflow (slot green), JupyterHub i monitoring.
3. Workery (w innych regionach niż master, bez publicznych IP) czekają na ten plik do 10 minut i dołączają do klastra.

Powiązania, których nie widać w jednym pliku:

- **Zduplikowana konfiguracja.** `master-init.sh` nie czyta katalogów `helm/` ani `k8s/`: ma własne kopie values i manifestów w heredocach oraz flagach `--set`. Z plików `helm/airflow/values-{green,blue}.yaml` korzysta tylko `green-blue-switch.sh deploy`. Zmiana JupyterHuba, monitoringu, alertów lub Service `airflow-active` wymaga edycji w obu miejscach.
- **Wersja Kubernetesa** jest w `master-init.sh` i `worker-join.sh`, a `CALICO_VERSION` musi ją wspierać. Repozytoria pkgs.k8s.io dla niewspieranych wersji mają wygasłe klucze i apt je odrzuca, więc wersję trzeba podnosić.
- **Limit procesorów** w projekcie GCP to 8 i VM-ki zużywają go w całości (2 + 2 + 4). Plan tego nie sprawdza, błąd pojawia się dopiero w `apply`.
- **Zmiana skryptu startowego nie przebudowuje VM-ki.** Terraform aktualizuje metadane w miejscu, a skrypt uruchamia się przy każdym starcie maszyny i nie jest idempotentny (`kubeadm init`, `helm install`). Żeby zmiana zadziałała, Deploy musi odtworzyć maszyny (`recreate_vms`), a to kasuje cały klaster z danymi.
- **Nowy parametr dla mastera** przechodzi przez: `terraform/variables.tf` → `metadata` w `terraform/vms.tf` → `curl` na początku `master-init.sh`; hasła dodatkowo przez `scripts/tf-env.sh` (`TF_VAR_*` z `.env`, wspólne dla `deploy.sh` i `destroy.sh`) oraz `env` joba `plan` i sekret w `deploy.yml`.
- **Green-blue.** Service `airflow-active` (NodePort 30080) wybiera pody po etykietach `component: webserver` i `slot`. Etykieta `slot` pochodzi z `labels.slot` w values i skrypt szuka po niej deploymentów, więc nie wolno jej usunąć. Scheduler w slocie standby ma 0 replik, a `switch` go skaluje.
- **Wspólna baza.** Oba sloty używają jednego Postgresa. Slot blue ma nowszą wersję Airflow (2.10.2) niż green (2.9.2), więc jego wdrożenie migruje wspólną bazę, a `rollback` przełącza tylko ruch i scheduler — nie cofa schematu.
- **Airflow instalujemy z `--wait`**, więc `migrateDatabaseJob` i `createUserJob` muszą mieć `useHelmHooks: false`. Inaczej pody czekają na migrację, a migracja na pody.
- **DAG-i** są czytane z hostPath `/opt/airflow/dags`, który istnieje tylko na masterze. Dlatego pody Airflow i serwery JupyterHuba mają `nodeSelector` na mastera i tolerancję na jego taint. Nowy komponent montujący DAG-i potrzebuje obu ustawień.
- **Katalog `dags/` nie jest nigdzie wdrażany automatycznie.** DAG-i analityków generuje szablon w `master-init.sh` (ta sama logika co w `dags/analityk_gcs_runner.py`). Bucket `*-dags` przechowuje skrypty, które te DAG-i pobierają; jego nazwę biorą ze zmiennej Airflow `dag_bucket`, którą ustawia `master-init.sh`.
- **Sztywne odwołania do slotu green:** `AIRFLOW_HOST` w JupyterHubie i cel scrape'owania w OTel Collectorze wskazują `airflow-green-webserver`, także po przełączeniu na blue.
- **Lista analityków** jest w `terraform/variables.tf` (`analitycy`) i osobno w `allowed_users` JupyterHuba (`master-init.sh` i `helm/jupyterhub/values.yaml`).
- **Porty NodePort** muszą być też w regule `allow_ui` w `terraform/network.tf`.
- **State Terraforma leży w GCS**, a blok `backend "gcs" {}` jest celowo pusty: bucket i prefix przychodzą przez `-backend-config`. Wcześniejszy lokalny state migruje administrator przed pierwszym uruchomieniem CI. Bez tego `plan` pokazuje tworzenie wszystkiego od zera.
- **Klucz SSH:** CI przekazuje treść w `ssh_public_key` (`vars.SSH_PUBLIC_KEY`). Gdy jest pusta, Terraform czyta plik z `ssh_pub_key_path`.

## Znane problemy

- Hasła są zapisane na stałe w `stress_test.py` i `helm/monitoring/kube-prometheus-values.yaml`. Nie powielaj ich i nie cytuj.
- Hasło admina JupyterHuba (`JUPYTERHUB_ADMIN_PASSWORD`) nie jest nigdzie używane: DummyAuthenticator ma jedno wspólne hasło, to dla analityków.
- Output `spark_master_ui` i `stress_test.py` dotyczą Sparka, którego ten projekt nie instaluje.
- `notebooks/airflow_helper.py` wywołuje DAG `analityk_run_script`, a istniejące DAG-i to `run_script_<analityk>` i `admin_run_script`.
- README odwołuje się do nieistniejących plików: `.env.example`, `Datasets/` i czterech dokumentów `*.md`. Podaje też Airflow 2.9.1, a `master-init.sh` nie przypina wersji i instaluje domyślną z charta 1.15.0 (2.9.3).
- `.gitignore` ignoruje `*.json`. Wyjątkami są `helm/**/*.json`, `.claude/settings.json` i `.github/rulesets/*.json`; inne pliki JSON wymagają kolejnego wyjątku. `.claude/settings.local.json` celowo pozostaje ignorowany.

## Commity: Conventional Commits

Każdy commit i tytuł PR ma format [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/):

```
<typ>(<opcjonalny zakres>): <krótki opis>

<opcjonalna treść — co i dlaczego>

<opcjonalna stopka, np. BREAKING CHANGE: ...>
```

- Typy: `feat`, `fix`, `docs`, `refactor`, `style`, `test`, `ci`, `build`, `chore`, `perf`, `revert`.
- Zakres to obszar repo, np. `terraform`, `helm`, `k8s`, `scripts`, `dags`, `monitoring`.
- Opis po angielsku, w trybie rozkazującym, małą literą, bez kropki, do ok. 72 znaków.
- Zmiana niekompatybilna: `!` po typie/zakresie albo stopka `BREAKING CHANGE:`.
- Jeden commit to jedna logiczna zmiana.

Przykłady:

```
feat(helm): pin airflow pods to the master node
fix(scripts): escape dollar sign in grafana log message
ci: run shellcheck on pull requests
```
