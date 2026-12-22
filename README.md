# Phase 3

## Architecture

L'application est désormais exposée par un Application Load Balancer dans deux zones de disponibilité. Le trafic HTTP est dirigé vers un groupe Auto Scaling lancé depuis un modèle de lancement EC2. Les instances applicatives sont réparties dans les sous-réseaux publics `public-a` et `public-b`. La base Amazon RDS reste isolée dans les sous-réseaux privés et n'accepte que MySQL depuis le groupe de sécurité des instances web.

Voir `phase3.drawio` pour le schéma détaillé.

## Synthèse 

### Résultats
- Le point d'entrée public est le DNS de l'Application Load Balancer.
- Le groupe Auto Scaling maintient 2 instances par défaut, avec une plage de 2 à 6 instances.
- Le dimensionnement est piloté par l'utilisation CPU moyenne avec une cible de 50 %.
- Les instances sont remplacées automatiquement si leurs contrôles ELB échouent.
- Amazon RDS reste accessible uniquement depuis les instances applicatives sur le port 3306.

### Choix techniques
- Application Load Balancer HTTP sur le port 80 pour la POC.
- Target groups avec contrôles de santé sur `/`.
- Déploiement multi-AZ du groupe EC2 avec des sous-réseaux publics dans `us-east-1a` et `us-east-1b`.
- Launch template avec le même script d'installation que la phase 2.
- Politique de mise à l'échelle réactive basée sur CPU.
- Conservation de RDS en instance unique, conformément à l'hypothèse du projet.

### Difficultés rencontrées
- Etape 1 : Difficulté à trouver un adresse pour les subnets non utilisés.
- Phase 3 : Terraform doit déclarer les sous-réseaux du load balancer dans au moins deux zones de disponibilité.

### Test de charge

Depuis AWS Cloud9, remplacer `<ALB_DNS>` par la sortie `application_url` puis exécuter le script de test de charge fourni pour la phase 3 :

```bash
./Script-2.sh http://<ALB_DNS>
```

# Phase 4

Le guide de conteneurisation, publication vers Amazon ECR et test local/EC2 est disponible dans [phase4.md](phase4.md).

# Phase 5

Le guide de la pipeline CI/CD GitHub Actions, de la publication ECR et du déploiement progressif est disponible dans [phase5.md](phase5.md).