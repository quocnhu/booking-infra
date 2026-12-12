pipeline {
  agent any

  environment {
    APP_DOMAIN = 'quocnhu.online'
    WWW_DOMAIN = 'www.quocnhu.online'
    CERTBOT_EMAIL = 'admin@quocnhu.online'
    POSTGRES_USER = 'admin'
    POSTGRES_DB = 'booking_project'
    PUBLIC_BASE_URL = 'https://quocnhu.online'
    SEED_ADMIN_EMAIL = 'admin@booking.local'
    COMPOSE_DISABLE_ENV_FILE = '1'
  }

  parameters {
    booleanParam(
      name: 'SEED_DATA',
      defaultValue: false,
      description: 'Build the db-init image and seed the database (use for a fresh database or a reset; the seed is idempotent for master data).'
    )
  }

  options {
    timestamps()
    buildDiscarder(logRotator(numToKeepStr: '20'))
    disableConcurrentBuilds()
    timeout(time: 30, unit: 'MINUTES')
  }

  stages {
    stage('Configure webhook') {
      steps {
        withCredentials([
          string(credentialsId: 'booking-webhook-token', variable: 'WEBHOOK_TOKEN')
        ]) {
          script {
            def token = (env.WEBHOOK_TOKEN ?: '').trim()
            if (token) {
              properties([
                pipelineTriggers([[
                  $class: 'GenericTrigger',
                  genericVariables: [
                    [key: 'ref', value: '$.ref'],
                    [key: 'repo', value: '$.repository.full_name']
                  ],
                  token: token,
                  tokenCredentialId: '',
                  causeString: 'Triggered by GitHub push',
                  printContributedVariables: true,
                  printPostContent: false,
                  silentResponse: false,
                  regexpFilterText: '$repo:$ref',
                  regexpFilterExpression: '^quocnhu/booking-infra:refs/heads/main$'
                ]])
              ])
            } else {
              echo 'booking-webhook-token is empty; webhook trigger not configured.'
            }
          }
        }
      }
    }

    stage('Checkout') {
      steps {
        cleanWs()
        checkout scm
      }
    }

    stage('Infrastructure pipeline') {
      stages {
        stage('Ensure shared resources') {
          steps {
            sh './scripts/ci/ensure-shared-resources.sh'
          }
        }

        stage('Prepare infrastructure secrets') {
          steps {
            withCredentials([
              string(credentialsId: 'booking-postgres-password', variable: 'POSTGRES_PASSWORD'),
              string(credentialsId: 'booking-redis-password', variable: 'REDIS_PASSWORD'),
              string(credentialsId: 'booking-jenkins-admin-password', variable: 'JENKINS_ADMIN_PASSWORD'),
              string(credentialsId: 'booking-webhook-token', variable: 'BOOKING_WEBHOOK_TOKEN'),
              string(credentialsId: 'booking-seed-admin-password', variable: 'SEED_ADMIN_PASSWORD'),
              string(credentialsId: 'booking-cloudflare-tunnel-token', variable: 'CLOUDFLARE_TUNNEL_TOKEN'),
              string(credentialsId: 'dockerhub-token', variable: 'DOCKERHUB_TOKEN')
            ]) {
              sh './scripts/ci/prepare-infra-secrets.sh'
            }
          }
        }

        stage('Validate infrastructure') {
          steps {
            sh './scripts/ci/test-infra.sh'
          }
        }

        stage('Build infrastructure images') {
          steps {
            sh './scripts/ci/build-infra.sh'
          }
        }

        stage('Deploy infrastructure') {
          steps {
            sh './scripts/ci/deploy-infra-ci.sh'
          }
        }

        stage('Seed database') {
          when {
            expression { params.SEED_DATA }
          }
          steps {
            sh './scripts/ci/seed.sh'
          }
        }

        stage('Smoke test infrastructure') {
          steps {
            sh './scripts/ci/infra-smoke-test.sh'
          }
        }
      }
    }
  }

  post {
    always {
      echo "${env.JOB_NAME} #${env.BUILD_NUMBER} finished: ${currentBuild.currentResult}"
    }
    failure {
      echo 'Infrastructure pipeline failed. Running containers were not recreated unless the deploy stage completed.'
    }
  }
}
