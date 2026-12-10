pipeline {
  agent any

  parameters {
    booleanParam(
      name: 'FORCE_BUILD',
      defaultValue: false,
      description: 'Run the infrastructure pipeline even when booking-infra files did not change.'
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
                  genericVariables: [[key: 'ref', value: '$.ref']],
                  token: token,
                  tokenCredentialId: '',
                  causeString: 'Triggered by GitHub push',
                  printContributedVariables: true,
                  printPostContent: false,
                  silentResponse: false,
                  regexpFilterText: '$ref',
                  regexpFilterExpression: 'refs/heads/main'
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
      when {
        anyOf {
          changeset 'booking-infra/**'
          expression { params.FORCE_BUILD }
        }
      }

      stages {
        stage('Prepare infrastructure secrets') {
          steps {
            withCredentials([
              string(credentialsId: 'booking-postgres-password', variable: 'POSTGRES_PASSWORD'),
              string(credentialsId: 'booking-redis-password', variable: 'REDIS_PASSWORD'),
              string(credentialsId: 'booking-jenkins-admin-password', variable: 'JENKINS_ADMIN_PASSWORD'),
              string(credentialsId: 'booking-webhook-token', variable: 'BOOKING_WEBHOOK_TOKEN'),
              string(credentialsId: 'booking-seed-admin-password', variable: 'SEED_ADMIN_PASSWORD'),
              string(credentialsId: 'dockerhub-token', variable: 'DOCKERHUB_TOKEN')
            ]) {
              sh './booking-infra/scripts/ci/prepare-infra-secrets.sh'
            }
          }
        }

        stage('Validate infrastructure') {
          steps {
            sh './booking-infra/scripts/ci/test.sh infra'
          }
        }

        stage('Build infrastructure images') {
          steps {
            sh './booking-infra/scripts/ci/build-infra.sh'
          }
        }

        stage('Deploy infrastructure') {
          steps {
            sh './booking-infra/scripts/ci/deploy-infra-ci.sh'
          }
        }

        stage('Smoke test infrastructure') {
          steps {
            sh './booking-infra/scripts/ci/infra-smoke-test.sh'
          }
        }
      }
    }
  }

  post {
    always {
      echo "booking-infra-ci #${env.BUILD_NUMBER} finished: ${currentBuild.currentResult}"
    }
    failure {
      echo 'Infrastructure pipeline failed. Running containers were not recreated unless the deploy stage completed.'
    }
  }
}
