# Guide d'administration AWS

Ce guide décrit le déploiement et les vérifications de l'infrastructure Terraform de la phase 3 : ALB public, instances EC2 gérées par Auto Scaling et base RDS MySQL privée.

## Prérequis

- Un compte AWS ou l'environnement AWS Academy du projet, avec les droits nécessaires pour créer VPC subnets, groupes de sécurité, ALB, EC2/Auto Scaling et RDS.
- AWS CLI et Terraform (version 1.0 ou supérieure) installés.
- Un accès AWS configuré. Dans Cloud9/AWS Academy, utiliser le rôle ou les identifiants temporaires fournis par l'atelier. En local, créer et sélectionner un profil AWS (AWS CLI demande les identifiants de façon interactive) :

  ```bash
  aws configure --profile projet
  aws configure set region us-east-1 --profile projet
  export AWS_PROFILE=projet
  ```

  Ne pas enregistrer de clés AWS dans ce dépôt.

Le code crée le VPC, les sous-réseaux, l'Internet Gateway et la table de routage. Les paramètres par défaut supposent la région `us-east-1`, l'AMI `ami-0f8a61b66d1accaee`, la paire de clés `vockey` et le profil IAM d'instance `LabInstanceProfile`. L'application fournie lit le secret Secrets Manager `Mydbsecret` dans `us-east-1`; conserver cette région, et vérifier que l'AMI, la paire de clés et le profil IAM existent. Le profil IAM des instances doit autoriser `secretsmanager:GetSecretValue` sur ce secret. Deux zones de disponibilité doivent être disponibles. Les CIDR utilisés dans le nouveau VPC sont `10.0.0.0/16`, avec les sous-réseaux `10.0.1.0/24`, `10.0.2.0/24`, `10.0.11.0/24` et `10.0.12.0/24`.

## 1. Vérifier l'accès AWS

Dans un terminal Bash (Cloud9, CloudShell ou Linux/macOS) :

```bash
aws sts get-caller-identity
aws configure get region
aws ec2 describe-availability-zones \
  --region us-east-1 \
  --query 'AvailabilityZones[?State==`available`].[ZoneName,State]' \
  --output table
aws ec2 describe-key-pairs --key-names vockey --region us-east-1 --output table
aws iam get-instance-profile --instance-profile-name LabInstanceProfile
```

Le code crée un VPC neuf ; il n'est pas nécessaire de fournir un ID de VPC existant. Les identifiants de compte et la région doivent toutefois correspondre à l'environnement AWS où vous voulez déployer.

## 2. Préparer les variables

À la racine du dépôt, créer un fichier local `terraform.tfvars` (il est ignoré par Git) :

```hcl
region               = "us-east-1"
ami_id               = "ami-xxxxxxxxxxxxxxxxx" # AMI Ubuntu de cette région
key_name             = "vockey"                 # paire de clés existante
asg_min_size         = 2
asg_desired_capacity = 2
asg_max_size         = 6
```

Supprimer toute ancienne ligne `vpc-default-id` ou `db_password` d'un fichier `terraform.tfvars` existant. Choisir une AMI Ubuntu compatible et une paire de clés présentes dans la région sélectionnée. Terraform demandera le mot de passe RDS dans le terminal pendant le plan ou l'application ; ne pas le mettre dans `terraform.tfvars` ni dans une commande. `sensitive = true` masque la valeur dans certaines sorties, mais Terraform l'enregistre tout de même dans l'état local : protéger cet état et ne pas le publier.

## 3. Déployer ou mettre à jour l'infrastructure

Exécuter depuis le répertoire du projet :

```bash
terraform init
terraform fmt -check
terraform validate
terraform plan
```

Terraform demande `db_password` dans le terminal. Saisir le mot de passe choisi, puis lire le plan et vérifier les ressources à créer. Pour appliquer, lancer :

```bash
terraform apply
```

Terraform redemande le même mot de passe, affiche le plan puis demande confirmation avant de créer les ressources. Terraform crée un VPC neuf, les sous-réseaux privés/publics, l'Internet Gateway et la route publique, RDS, le secret `Mydbsecret` (JSON avec `user`, `password`, `host` et `db`), l'ALB, le launch template et l'Auto Scaling Group. Au premier démarrage, le script crée la table `students` si elle n'existe pas. Une mise à jour du launch template ne remplace pas automatiquement les instances déjà en service.

## 4. Récupérer l'URL et vérifier le déploiement

```bash
terraform output
APP_URL="$(terraform output -raw application_url)"
echo "$APP_URL"
curl -i "$APP_URL"
```

Ouvrir également l'URL affichée dans un navigateur et tester les opérations de consultation, ajout, modification et suppression des dossiers étudiants.

Si le launch template ou le secret est modifié, remplacer les anciennes instances pour que le bootstrap recharge les identifiants et initialise la table. Si l'organisation interdit `autoscaling:StartInstanceRefresh`, remplacer une instance à la fois :

```bash
aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names students-asg \
  --region us-east-1 \
  --query 'AutoScalingGroups[0].Instances[*].{Id:InstanceId,Version:LaunchTemplate.Version,Health:HealthStatus}' \
  --output table
aws autoscaling terminate-instance-in-auto-scaling-group \
  --instance-id i-xxxxxxxxxxxxxxxxx \
  --no-should-decrement-desired-capacity \
  --region us-east-1
```

Attendre que la nouvelle instance utilise la version courante du launch template et soit `Healthy` dans le target group avant de remplacer la seconde instance.

Le code HTTP `304 Not Modified` indique une réponse de cache, ce n'est pas à lui seul une erreur. Tester la route des étudiants sans cache :

```bash
curl -i -H 'Cache-Control: no-cache' "$(terraform output -raw application_url)/students/"
```

La réponse attendue est `200`. Une page d'erreur applicative indique plutôt un souci de connexion SQL ou de secret ; vérifier que le secret existe sous le nom exact `Mydbsecret`, qu'il contient les clés JSON `user`, `password`, `host` et `db`, que la table `students` a été créée et que `LabInstanceProfile` peut lire le secret.

Contrôler l'état de l'Auto Scaling Group et des cibles de l'équilibreur :

```bash
aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names students-asg \
  --query 'AutoScalingGroups[0].{Min:MinSize,Desired:DesiredCapacity,Max:MaxSize,Instances:Instances[*].{Id:InstanceId,Health:HealthStatus,Lifecycle:LifecycleState}}' \
  --output table

TARGET_GROUP_ARN="$(aws elbv2 describe-target-groups \
  --names students-tg \
  --query 'TargetGroups[0].TargetGroupArn' \
  --output text)"
aws elbv2 describe-target-health \
  --target-group-arn "$TARGET_GROUP_ARN" \
  --output table
```

Les cibles doivent apparaître `healthy`. Pour examiner les erreurs du démarrage sur une instance EC2, récupérer son ID avec `describe-auto-scaling-groups`, puis lancer :

```bash
aws ec2 get-console-output --instance-id i-xxxxxxxxxxxxxxxxx --latest --output text
```

## 5. Observer la mise à l'échelle

La politique de suivi de cible vise 50 % d'utilisation CPU moyenne et l'Auto Scaling Group peut varier de 2 à 6 instances. Envoyer une charge de test depuis un environnement autorisé, puis observer `Desired` et `Instances` avec la commande `describe-auto-scaling-groups` ci-dessus. Il faut parfois plusieurs minutes pour que les métriques CloudWatch et les changements de capacité soient visibles.

Le script de test de charge `Script-2` mentionné dans les consignes provient des scripts Cloud9 de l'atelier et n'est pas inclus dans ce dépôt. Utiliser uniquement une charge modérée sur cette POC et surveiller les coûts AWS.

## Dépannage rapide

- **`InvalidSubnet.Conflict`** : un CIDR codé en dur dans `main.tf` chevauche un sous-réseau existant du VPC. Choisir des CIDR disponibles et modifier les sous-réseaux avant de relancer le plan.
- **Échec de création du VPC ou des sous-réseaux** : vérifier les permissions AWS et que les CIDR `10.0.0.0/16` et ses sous-réseaux ne sont pas déjà utilisés dans le compte.
- **Échec de création de l'ALB ou sous-réseaux non publics** : vérifier que deux zones de disponibilité sont accessibles et que la table de routage publique a une route `0.0.0.0/0` vers l'Internet Gateway créée par Terraform.
- **`DBSubnetGroupAlreadyExists`** : un groupe RDS avec ce nom existe déjà. Cette configuration utilise `students-db-subnets-p3` pour éviter le groupe laissé par un ancien déploiement ; ne supprimer l'ancien groupe qu'après avoir confirmé qu'aucune base ne l'utilise.
- **`DBInstanceAlreadyExists`** : une instance RDS portant déjà l'identifiant `students-db` existe hors de l'état Terraform. Vérifier son compte, sa région et ses données avec `aws rds describe-db-instances`. Si elle doit être conservée, ne pas la supprimer ; l'importer et vérifier soigneusement le plan. Si elle doit être effacée, prendre un snapshot ou confirmer qu'aucune donnée n'est à garder, la supprimer, puis attendre son état `deleted` avant de relancer Terraform.
- **Secret `Mydbsecret` déjà existant** : vérifier qu'il appartient à cette application. S'il n'est pas déjà dans `terraform state list`, l'importer afin que Terraform puisse créer sa nouvelle version avec les identifiants RDS actuels :

  ```bash
  SECRET_ARN=$(aws secretsmanager describe-secret \
    --secret-id Mydbsecret \
    --region us-east-1 \
    --query ARN \
    --output text)
  terraform import aws_secretsmanager_secret.students_db "$SECRET_ARN"
  ```

  Depuis PowerShell, affecter d'abord la sortie à une variable :

  ```powershell
  $secretArn = aws secretsmanager describe-secret --secret-id Mydbsecret --region us-east-1 --query ARN --output text
  terraform import aws_secretsmanager_secret.students_db "$secretArn"
  ```

  Ensuite, vérifier `terraform plan` avant `terraform apply`. Ne pas supprimer le secret ou en créer un autre nom : l'application utilise exactement `Mydbsecret`.
- **Erreur sur la page des étudiants** : l'application dépend de `Mydbsecret` dans `us-east-1`, avec les clés JSON `user`, `password`, `host` et `db`. Vérifier les droits `secretsmanager:GetSecretValue` du profil d'instance et que les instances actives utilisent la dernière version du launch template. Si `StartInstanceRefresh` est interdit par une SCP, les remplacer une par une.
- **Description de groupe de sécurité invalide** : AWS n'accepte qu'un ensemble restreint de caractères ASCII dans ce champ ; garder les descriptions sans accents ni apostrophes.
- **Aucune cible saine** : vérifier que le port 80 est ouvert du groupe de sécurité ALB vers celui des instances, que l'application démarre, et que son contrôle de santé sur `/` renvoie un code HTTP `200` à `399`.
- **Erreur IAM au lancement** : confirmer que `LabInstanceProfile` existe et que les instances peuvent télécharger les dépendances et lire les secrets requis par l'application.
- **`InvalidAMIID.NotFound` ou erreur de clé** : choisir une AMI Ubuntu et une paire de clés existantes dans la région spécifiée par `region`.

Après un `apply` interrompu, inspecter `terraform state list` et les ressources dans AWS avant de relancer : des ressources peuvent avoir été créées partiellement. Pour l'erreur d'attachement d'Internet Gateway, vérifier en particulier l'ID d'IGW indiqué par AWS et son état d'attachement ; ne supprimer une passerelle que si elle est bien détachée et inutilisée.

## Nettoyer les ressources

Pour supprimer l'infrastructure créée par Terraform :

```bash
terraform plan -destroy
terraform destroy
```

Vérifier soigneusement le plan avant confirmation : cette commande supprime aussi l'ALB, les instances, les sous-réseaux et la base RDS. La configuration RDS actuelle utilise `skip_final_snapshot = true`, donc la suppression ne conserve pas automatiquement de snapshot final. Sauvegarder les données nécessaires avant le nettoyage.

## Notes de sécurité

Cette configuration est une POC HTTP publique, conformément aux hypothèses des consignes. Le groupe de sécurité des instances autorise actuellement SSH depuis `0.0.0.0/0` ; avant tout usage réel, limiter cette règle à une adresse IP/CIDR d'administration ou supprimer SSH. Pour une exploitation durable, activer HTTPS, protéger l'état Terraform et gérer les identifiants avec un mécanisme de secrets adapté.
