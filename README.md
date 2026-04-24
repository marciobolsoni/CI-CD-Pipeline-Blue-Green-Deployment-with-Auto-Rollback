# 🚀 CI/CD Pipeline — Blue/Green Deployment with Auto Rollback

![Pipeline](https://img.shields.io/badge/Pipeline-CodePipeline-orange?logo=amazonaws)
![Coverage](https://img.shields.io/badge/Coverage-85%25-brightgreen)
![Security](https://img.shields.io/badge/SAST-Enabled-blue)
![License](https://img.shields.io/badge/License-MIT-green)

Pipeline de entrega contínua enterprise-grade com deploy Blue/Green, aprovação manual para produção e rollback automático baseado em CloudWatch Alarms. Construído inteiramente com AWS-native tools.

---

## 🏗️ Arquitetura do Pipeline

```
  Developer
      │
      │  git push
      ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │ Stage 1 — SOURCE                                                    │
  │  CodeCommit Repository (main branch trigger)                        │
  └──────────────────────────────┬──────────────────────────────────────┘
                                 │
                                 ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │ Stage 2 — BUILD                                                     │
  │  CodeBuild: npm install → npm test → npm run build                  │
  │  Artifacts cached in S3 (SSE-KMS)                                   │
  └──────────────────────────────┬──────────────────────────────────────┘
                                 │
                                 ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │ Stage 3 — TEST & SECURITY                                           │
  │  ├── Unit Tests + Coverage Report (Jest/LCOV → CodeBuild Reports)  │
  │  └── SAST Scan (npm audit + SonarQube via Parameter Store token)    │
  └──────────────────────────────┬──────────────────────────────────────┘
                                 │
                                 ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │ Stage 4 — DEPLOY STAGING                                            │
  │  CodeDeploy → Blue/Green EC2 (Auto Scaling Group)                   │
  │  ├── BeforeInstall: backup config, drain connections                │
  │  ├── AfterInstall: start app, configure nginx                       │
  │  └── ValidateService: health check + smoke tests                    │
  └──────────────────────────────┬──────────────────────────────────────┘
                                 │
                                 ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │ Stage 5 — MANUAL APPROVAL                                           │
  │  SNS notification → reviewer                                        │
  │  72h timeout → auto-reject                                          │
  └──────────────────────────────┬──────────────────────────────────────┘
                                 │  Approved
                                 ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │ Stage 6 — DEPLOY PRODUCTION (Blue/Green)                            │
  │  CodeDeploy: Traffic shift 10% → wait 5min → 100% Green            │
  │                                                                     │
  │  CloudWatch Alarm monitors error rate during shift:                 │
  │  If errors > threshold → automatic rollback to Blue                 │
  │  Green fleet fully healthy → Blue fleet terminated                  │
  └─────────────────────────────────────────────────────────────────────┘
```

---

## 🌍 Ambientes

| Ambiente  | Branch    | Deploy Strategy     | Approval | URL                          |
|-----------|-----------|---------------------|----------|------------------------------|
| Dev       | `develop` | In-place            | Auto     | dev.myapp.internal           |
| Staging   | `main`    | Blue/Green          | Auto     | staging.myapp.com            |
| Prod      | `main`    | Blue/Green (canary) | Manual   | myapp.com                    |

---

## 🔵🟢 Como Funciona o Blue/Green

1. **Blue (atual)** continua servindo 100% do tráfego
2. CodeDeploy provisiona o **Green** (nova versão) em paralelo
3. **Smoke tests** rodam no Green via Load Balancer listener rule temporária
4. Tráfego é **gradualmente migrado**: 10% → espera 5 min → 100%
5. CloudWatch Alarm monitora `5xx rate` durante a migração
6. Se alarme disparar → rollback automático (tráfego volta ao Blue em segundos)
7. Se tudo OK → Blue é descomissionado após 1 hora (permite rollback manual)

---

## ⚙️ Configuração Necessária

```bash
# 1. Configurar token do SonarQube no Parameter Store
aws ssm put-parameter \
  --name /cicd/sonar-token \
  --value "seu-token-aqui" \
  --type SecureString

# 2. Criar par de chaves EC2
aws ec2 create-key-pair --key-name cicd-pipeline-key

# 3. Deploy do pipeline
aws cloudformation deploy \
  --template-file pipeline/pipeline.yaml \
  --stack-name cicd-pipeline \
  --capabilities CAPABILITY_IAM CAPABILITY_NAMED_IAM \
  --parameter-overrides \
    GitBranch=main \
    AppName=myapp \
    NotificationEmail=seu@email.com

# 4. Adicionar remote do CodeCommit
git remote add codecommit \
  https://git-codecommit.us-east-1.amazonaws.com/v1/repos/myapp-repo

# 5. Push para disparar o pipeline
git push codecommit main
```

---

## 🔄 Rollback Procedure

### Rollback Automático (CloudWatch Alarm)
Configurado automaticamente — ocorre em < 60 segundos se:
- Taxa de erros 5xx > 5% por 2 períodos consecutivos de 1 minuto
- Latência P99 > 3 segundos

### Rollback Manual
```bash
# Ver histórias de deployments
aws deploy list-deployments \
  --application-name myapp \
  --deployment-group-name myapp-prod

# Rollback manual para deployment anterior
aws deploy stop-deployment --deployment-id d-XXXXXXXXX

# Ou via console: CodeDeploy → Deployments → Stop and rollback
```

---

## 💰 Custo Estimado

| Serviço        | Uso                          | Custo/mês     |
|----------------|------------------------------|---------------|
| CodeCommit     | 1 repositório                | $0.00 (free)  |
| CodePipeline   | 1 pipeline ativo             | $1.00         |
| CodeBuild      | 100 builds × 5 min           | ~$0.50        |
| CodeDeploy     | Deployments EC2              | $0.00 (free)  |
| S3             | Artifacts (~1 GB)            | ~$0.023       |
| SNS            | Notificações do pipeline     | $0.00 (free)  |
| CloudWatch     | Alarms + Logs                | ~$0.30        |
| **Total**      |                              | **~$1.82/mês**|

---

## 📊 Métricas do Pipeline

Verifique no CloudWatch Dashboard:
- **Lead Time**: tempo do commit até produção
- **Deployment Frequency**: número de deploys/dia
- **MTTR**: tempo médio de recuperação após falha
- **Change Failure Rate**: % de deploys que causam rollback
