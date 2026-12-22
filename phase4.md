# Phase 4 - Packaging de l'application

## Architecture

Le Dockerfile récupère le code applicatif distribué pour le projet, installe ses dépendances et construit une image qui écoute sur le port `3000`. L'image est stockée dans Amazon ECR. En local, le conteneur peut servir la page d'accueil ; l'accès à RDS depuis un poste hors du VPC reste bloqué volontairement. Sur une instance EC2 du VPC, le conteneur peut lire `Mydbsecret` via le profil IAM de l'instance et joindre la base privée.

```mermaid
flowchart LR
    Dev[Poste de développement] -->|docker build / push| ECR[Amazon ECR]
    Dev -->|test localhost:8080| Local[Conteneur local :3000]
    ECR -->|docker pull| EC2[Instance EC2 de test]
    EC2 -->|Secrets Manager| Secret[Mydbsecret]
    EC2 -->|MySQL 3306| RDS[(RDS privé)]
```

Le conteneur ne contient aucun identifiant AWS ou mot de passe de base. Il utilise la chaîne d'identifiants AWS (variables d'environnement en local, rôle IAM sur EC2).

## Prérequis

- Docker avec un moteur Linux démarré (Docker Desktop sur Windows).
- AWS CLI authentifié dans le compte et la région `us-east-1`.
- Terraform initialisé et les ressources des phases précédentes déployées.
- Droits AWS de création et de push ECR pour le développeur (`ecr:GetAuthorizationToken`, `ecr:BatchCheckLayerAvailability`, `ecr:CompleteLayerUpload`, `ecr:InitiateLayerUpload`, `ecr:PutImage`, `ecr:UploadLayerPart`).
- Pour tirer l'image depuis EC2, `LabInstanceProfile` doit aussi permettre `ecr:GetAuthorizationToken`, `ecr:BatchCheckLayerAvailability`, `ecr:BatchGetImage` et `ecr:GetDownloadUrlForLayer`, en plus de la lecture du secret `Mydbsecret`.

L'application fournie lit le secret `Mydbsecret` dans `us-east-1`. Garder cette région pour le déploiement.

## 1. Créer le dépôt ECR

Depuis PowerShell à la racine du dépôt :

```powershell
terraform fmt -check
terraform validate
terraform plan
terraform apply
```

Vérifier le plan avant de confirmer. L'application Terraform demande aussi la variable sensible `db_password` si elle n'est pas fournie autrement ; saisir le mot de passe actuel de RDS. Le dépôt ECR créé par Terraform est récupérable avec :

Ne pas fournir de mot de passe provisoire : une valeur différente peut faire planifier le remplacement du mot de passe RDS et de la version du secret. Si le plan affiche ces changements alors qu'ils ne sont pas souhaités, l'annuler et vérifier la valeur saisie.

```powershell
$repo = terraform output -raw ecr_repository_url
$registry = $repo.Split('/')[0]
```

## 2. Construire et publier l'image

Le code source n'est pas présent dans le dépôt Git : le Dockerfile récupère à la construction l'archive publique utilisée par le script de la phase 2. Construire et pousser l'image :

```powershell
aws ecr get-login-password --region us-east-1 |
  docker login --username AWS --password-stdin $registry

docker build -t students-app:phase4 .
docker tag students-app:phase4 "${repo}:phase4"
docker push "${repo}:phase4"
```

Le scan d'image à l'envoi est activé dans le dépôt ECR.

## 3. Tester localement

Le conteneur écoute sur le port `3000`, publié localement sur `8080`. Fournir des identifiants AWS temporaires sans les inclure dans l'image :

```powershell
docker run --rm --name students-app-local -p 8080:3000 `
  -e AWS_ACCESS_KEY_ID `
  -e AWS_SECRET_ACCESS_KEY `
  -e AWS_SESSION_TOKEN `
  students-app:phase4
```

Dans un autre terminal :

```powershell
curl.exe -i http://localhost:8080/
```

La page d'accueil doit répondre `200`. La route `/students/` depuis un poste local hors du VPC ne pourra pas joindre RDS, qui reste privé ; ne pas rendre la base publique pour ce test. Arrêter le conteneur avec `Ctrl+C`.

Si les identifiants AWS sont dans un profil partagé plutôt que dans les variables d'environnement, monter le dossier `.aws` en lecture seule :

```powershell
docker run --rm --name students-app-local -p 8080:3000 `
  -e AWS_PROFILE=projet `
  --mount "type=bind,source=$($env:USERPROFILE)\.aws,target=/home/node/.aws,readonly" `
  students-app:phase4
```

## 4. Tester sur une instance EC2

Utiliser une instance EC2 de test dans le VPC, ou une instance applicative existante pour un test temporaire. Une instance de l'Auto Scaling Group peut être remplacée ultérieurement ; ne considérer ce lancement manuel que comme un test de package.

Depuis PowerShell, récupérer l'URL de l'image et ouvrir une session SSM sur l'instance :

```powershell
$repo = terraform output -raw ecr_repository_url
$instanceId = "<ID_INSTANCE_EC2>"
aws ssm start-session --target $instanceId --region us-east-1
```

Dans la session EC2 :

```bash
sudo apt-get update
sudo apt-get install -y docker.io unzip curl
curl --fail --location https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip -o /tmp/awscliv2.zip
unzip -q /tmp/awscliv2.zip -d /tmp
sudo /tmp/aws/install
rm -rf /tmp/aws /tmp/awscliv2.zip

REPO="<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/students-app"
REGISTRY="${REPO%%/*}"
aws ecr get-login-password --region us-east-1 |
  sudo docker login --username AWS --password-stdin "$REGISTRY"

sudo docker pull "${REPO}:phase4"
sudo docker run -d --name students-app-phase4 \
  --network host \
  -e APP_PORT=3000 \
  "${REPO}:phase4"

curl -i http://127.0.0.1:3000/
curl -i http://127.0.0.1:3000/students/
```

Le mode réseau `host` permet au conteneur d'utiliser le rôle IAM de l'instance et la route vers RDS sans ouvrir un nouveau port entrant. Le port `3000` ne remplace pas l'application de la phase 3 sur le port `80`.

Une fois le test terminé :

```bash
sudo docker rm -f students-app-phase4
sudo docker image rm "${REPO}:phase4"
sudo docker logout "$REGISTRY"
```

## Dépannage

- **Le moteur Docker ne répond pas** : vérifier `docker version` et démarrer Docker Desktop ; la section `Server` doit afficher une version.
- **Échec de push ECR** : vérifier la région, les permissions ECR et la valeur de `$registry`.
- **`AccessDenied` au pull sur EC2** : ajouter les droits ECR de lecture au profil `LabInstanceProfile`.
- **Accueil local OK mais `/students/` en erreur** : c'est attendu hors du VPC puisque RDS est privé. Tester la route étudiants sur EC2.
- **`AccessDenied` Secrets Manager sur EC2** : vérifier que le rôle peut lire `Mydbsecret` dans `us-east-1`.

## Résultats et choix techniques

- Image Docker construite à partir de la même archive applicative que la phase 2.
- Image hébergée dans ECR avec chiffrement AES-256 et scan à l'envoi.
- Port interne du conteneur séparé du port `80` de l'application existante pour permettre un test EC2 sans la remplacer.
- Identifiants DB conservés dans Secrets Manager ; aucun secret ou fichier de credentials n'est intégré à l'image.
- L'archive applicative dépend de l'AWS SDK for JavaScript v2, désormais en fin de support ; l'audit npm des dépendances signale aussi des vulnérabilités héritées. La mise à niveau de ces dépendances est à traiter séparément sans changer le code applicatif fourni dans cette phase.

### Tests réalisés

- `docker build -t students-app:phase4 .` : image construite.
- Test local de `http://localhost:8080/` : HTTP `200`.
- Image `students-app:phase4` publiée dans ECR.
- Test sur EC2 : accueil et `/students/` répondent HTTP `200`; conteneur déclaré `healthy`.
