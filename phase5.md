# Phase 5 - Pipeline CI/CD

## Objectif et architecture

GitHub Actions valide Terraform et l'image Docker à chaque pull request vers `main`. Après fusion sur `main`, la pipeline construit l'image et la publie dans Amazon ECR sous deux tags : le SHA du commit pour garder une version identifiable, et le tag mutable `phase5` utilisé par les nouvelles instances EC2.

Après l'activation explicite du déploiement, la pipeline remplace les instances de l'Auto Scaling Group une par une et attend que chaque remplaçante soit saine avant de continuer. Elle termine par un test de charge léger sur l'URL de l'ALB. Les identifiants AWS sont obtenus avec OIDC ; aucune clé AWS persistante n'est enregistrée dans GitHub.

```mermaid
flowchart LR
    Dev[Pull request ou push sur main] --> GH[GitHub Actions]
    GH -->|format, validate, build, smoke test| QA[Contrôles CI]
    GH -->|OIDC| IAM[Rôle AWS limité]
    QA --> ECR[Amazon ECR]
    IAM -->|push image| ECR
    ECR -->|tag phase5| EC2[Instances EC2 de l'ASG]
    IAM -->|remplacement séquentiel| ASG[Auto Scaling]
    ASG --> ALB[Application Load Balancer]
    ALB --> EC2
    EC2 -->|Secrets Manager| Secret[Mydbsecret]
    EC2 -->|MySQL privé| RDS[(Amazon RDS)]
    GH -->|test de charge limité| ALB
```

Le renouvellement séquentiel n'utilise pas `StartInstanceRefresh`, explicitement refusé par la SCP du compte de laboratoire. L'action termine une seule instance à la fois sans réduire la capacité désirée, puis attend une remplaçante `InService` et saine avant de poursuivre.

## Contenu de la pipeline

- **Qualité**, sur chaque pull request vers `main` : `terraform fmt`, `terraform validate`, construction de l'image et smoke test HTTP local.
- **Publication**, après fusion sur `main` : push du tag SHA et de `phase5` vers ECR.
- **Déploiement**, uniquement si la variable GitHub `PHASE5_DEPLOY_ENABLED` vaut `true` : remplacement séquentiel des instances de `students-asg`.
- **Test de charge**, après le déploiement : 30 requêtes HTTP vers `/`, avec 5 requêtes concurrentes. Ce test est volontairement borné et ne modifie pas les données.
- **Rollback** : lancer `workflow_dispatch` sur `main` en fournissant le SHA Git de 40 caractères de l'image déjà publiée dans `image_tag`. La pipeline replace alors le tag ECR `phase5` avec cette version et effectue le même déploiement séquentiel.

Les contrôles CI ne nécessitent pas d'identifiants AWS. Les étapes ECR utilisent un rôle GitHub Actions assumé temporairement par OIDC.

## Pré-requis AWS et GitHub

1. Le dépôt ECR `students-app`, le VPC, l'ALB, le groupe `students-asg`, RDS et le secret `Mydbsecret` doivent exister.
2. Le profil IAM des instances (`LabInstanceProfile`) doit pouvoir lire `Mydbsecret` et tirer l'image ECR : `ecr:GetAuthorizationToken`, `ecr:BatchCheckLayerAvailability`, `ecr:BatchGetImage` et `ecr:GetDownloadUrlForLayer`.
3. Un administrateur AWS doit avoir créé le fournisseur OIDC GitHub (`https://token.actions.githubusercontent.com`) et le rôle de déploiement. Dans les comptes de cours, la création de rôles IAM peut être bloquée ; dans ce cas, demander à l'administrateur du compte de créer le fournisseur et le rôle.
4. Dans GitHub, créer l'environnement `production` et y définir le secret `AWS_ROLE_ARN` avec l'ARN du rôle OIDC. Ajouter éventuellement des approbateurs obligatoires dans les règles de protection de l'environnement.
5. Définir la variable de dépôt `PHASE5_DEPLOY_ENABLED` à `false` ou la laisser absente jusqu'à la fin de l'initialisation décrite ci-dessous.

### Exemple de relation de confiance OIDC

Remplacer `<ACCOUNT_ID>` par l'identifiant AWS. Cette confiance limite l'utilisation du rôle à cet environnement précis de ce dépôt.

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {
      "Federated": "arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"
    },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {
        "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
        "token.actions.githubusercontent.com:sub": "repo:kat-eul/projet_architecture_as_code_eugeubeugeu:environment:production"
      }
    }
  }]
}
```

### Permissions minimales du rôle de pipeline

Remplacer `<ACCOUNT_ID>` par l'identifiant AWS. Le rôle peut publier l'image et remplacer les instances, mais n'a pas accès au mot de passe de la base ni à son secret.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "ecr:GetAuthorizationToken",
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "ecr:BatchCheckLayerAvailability",
        "ecr:BatchGetImage",
        "ecr:CompleteLayerUpload",
        "ecr:InitiateLayerUpload",
        "ecr:PutImage",
        "ecr:UploadLayerPart"
      ],
      "Resource": "arn:aws:ecr:us-east-1:<ACCOUNT_ID>:repository/students-app"
    },
    {
      "Effect": "Allow",
      "Action": [
        "autoscaling:DescribeAutoScalingGroups",
        "elasticloadbalancing:DescribeLoadBalancers",
        "sts:GetCallerIdentity"
      ],
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": "autoscaling:TerminateInstanceInAutoScalingGroup",
      "Resource": "arn:aws:autoscaling:us-east-1:<ACCOUNT_ID>:autoScalingGroup:*:autoScalingGroupName/students-asg"
    }
  ]
}
```

Les politiques d'organisation peuvent encore refuser une action malgré cette politique IAM. Le rôle ne doit pas recevoir `autoscaling:StartInstanceRefresh` : la pipeline n'utilise pas cette API.

## Initialisation et activation

L'ordre évite qu'une nouvelle instance démarre avec un tag d'image absent ou avec l'ancien script de lancement.

1. Ajouter cette branche au dépôt et ouvrir une pull request vers `main`. La pipeline exécute les validations et le smoke test ; elle ne publie ni ne déploie depuis une pull request.
2. Configurer le rôle OIDC et le secret GitHub `AWS_ROLE_ARN`. Laisser `PHASE5_DEPLOY_ENABLED` absent ou à `false`.
3. Fusionner sur `main`. La pipeline publie l'image `phase5` dans ECR, mais ne touche pas à l'Auto Scaling Group.
4. Depuis PowerShell, à la racine du dépôt, mettre à jour le modèle de lancement :

   ```powershell
   terraform fmt -check
   terraform init
   terraform validate
   terraform plan
   terraform apply
   ```

   Fournir le mot de passe RDS actuel pour `db_password`. Examiner le plan et l'annuler si Terraform propose un changement non souhaité du mot de passe RDS ou du secret. Cette modification crée une nouvelle version du modèle de lancement utilisant l'image ECR `phase5` et le script de démarrage conteneurisé. Elle ne lance pas `StartInstanceRefresh`.
5. Dans les variables du dépôt GitHub, définir `PHASE5_DEPLOY_ENABLED` à `true`. Depuis l'onglet **Actions**, sélectionner **Phase 5 CI/CD**, lancer **Run workflow** sur `main` et laisser `image_tag` vide. La pipeline republie le commit courant puis déploie.
6. Après cette initialisation, chaque push fusionné sur `main` déclenche automatiquement build, publication, remplacement séquentiel et test de charge.

Le script de démarrage installe Docker et Nginx, tire l'image ECR avec le profil IAM de l'instance, initialise la table `students` si nécessaire et fait passer le trafic du port 80 vers le conteneur sur le port 3000. Le port 3000 n'est pas ouvert dans le groupe de sécurité.

## Vérification et dépannage

- Dans **Actions**, vérifier que les jobs qualité, publication, remplacement et test de charge sont verts.
- Vérifier l'URL publique avec `terraform output -raw application_url`; la page d'accueil doit répondre HTTP 200.
- Pour tester les étudiants, ouvrir `.../students/` depuis l'URL de l'ALB ; RDS reste privé.
- **`AccessDenied` sur OIDC** : vérifier le fournisseur OIDC, le secret `AWS_ROLE_ARN`, l'environnement `production` et la condition `sub` du rôle.
- **`AccessDenied` sur le remplacement ASG** : vérifier les droits `TerminateInstanceInAutoScalingGroup` et les SCP du compte. Ne pas remplacer l'étape par `StartInstanceRefresh` si cette API est explicitement refusée.
- **Nouvelle instance non saine** : vérifier les journaux `/var/log/cloud-init-output.log`, le rôle `LabInstanceProfile`, l'accès ECR et le secret `Mydbsecret`. L'ASG conserve sa capacité et la pipeline s'arrête au délai d'attente au lieu de terminer l'instance suivante.
- **Rollback** : dans **Run workflow**, fournir dans `image_tag` le SHA Git de l'image publiée à rétablir. Les images conservent aussi un tag SHA pour faciliter l'identification des versions.

## Résultats attendus

- Les pull requests valident Terraform et l'image sans identifiants AWS.
- Les commits fusionnés sont versionnés dans ECR par SHA et par le tag de déploiement `phase5`.
- Les instances sont déployées progressivement derrière l'ALB, sans utiliser l'API AWS bloquée par la SCP.
- Les identifiants AWS sont temporaires via OIDC ; les secrets de base restent dans Secrets Manager.
