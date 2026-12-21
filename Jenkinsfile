pipeline {
  agent { label 'campus-linux' }
  options { skipDefaultCheckout(true); disableConcurrentBuilds(); timestamps() }
  parameters {
    booleanParam(name: 'RUN_EXTERNAL_LAB', defaultValue: false,
      description: 'Enable the separately authorized registry push and Minikube deployment')
  }
  triggers { githubPush() }
  stages {
    stage('Fetch') {
      steps {
        deleteDir()
        script {
          def info = checkout scm
          echo "Checkout OK ${info.GIT_URL} ${info.GIT_BRANCH} ${info.GIT_COMMIT}"
          env.TAG = "${info.GIT_COMMIT.take(12)}-${env.BUILD_NUMBER}"
          env.RUN_ID = "campus-${env.TAG}"
          env.COMPOSE_PROJECT_NAME = env.RUN_ID
          if (params.RUN_EXTERNAL_LAB) {
            if (!(env.HUB_USER ==~ /[a-z0-9][a-z0-9_-]+/)) { error('Set HUB_USER') }
            env.PREFIX = "${env.HUB_USER}/campus"
          } else {
            env.PREFIX = 'local/campus'
          }
        }
        sh 'mkdir results'
      }
    }
    stage('Build') {
      agent { docker { image 'python:3.13.7-slim-bookworm'; reuseNode true } }
      steps {
        sh 'bash ops/ci.sh build'
      }
    }
    stage('Unit') {
      agent { docker { image 'python:3.13.7-slim-bookworm'; reuseNode true } }
      steps {
        sh 'bash ops/ci.sh unit'
      }
      post { always { junit 'results/unit.xml' } }
    }
    stage('Images') {
      steps {
        sh 'bash ops/ci.sh images'
      }
    }
    stage('Selenium') {
      steps {
        sh 'bash ops/ci.sh selenium'
      }
      post { always { junit 'results/browser.xml' } }
    }
    stage('Publish') {
      when { expression { params.RUN_EXTERNAL_LAB } }
      steps {
        script {
          docker.withRegistry('https://index.docker.io/v1/', 'campus-hub') {
            sh '''
              set -eu
              for role in web orders catalog db; do docker push "$PREFIX-$role:$TAG"; done
              docker push "$PREFIX-web:$TAG-v2"
            '''
          }
        }
      }
    }
    stage('Minikube and monitoring') {
      when { expression { params.RUN_EXTERNAL_LAB } }
      options { timeout(time: 20, unit: 'MINUTES') }
      steps { sh 'bash ops/cluster.sh deploy' }
    }
    stage('Experiments') {
      when { expression { params.RUN_EXTERNAL_LAB } }
      options { timeout(time: 30, unit: 'MINUTES') }
      steps { sh 'bash ops/cluster.sh experiment' }
    }
  }
  post {
    always {
      archiveArtifacts artifacts: 'results/*.html,results/*.xml,results/*.png,results/*.csv,results/*.log,results/*.txt', allowEmptyArchive: true
    }
    cleanup {
      script {
        if (env.PREFIX && env.RUN_ID) {
          if (fileExists('results/cluster-state/owner')) {
            sleep time: 15, unit: 'MINUTES'
          }
          int cleanupStatus = sh(script: 'bash ops/ci-cleanup.sh > results/cleanup.log 2>&1', returnStatus: true)
          sh 'cat results/cleanup.log'
          archiveArtifacts artifacts: 'results/cleanup.log', allowEmptyArchive: false
          if (cleanupStatus != 0) {
            error("Scoped cleanup failed (${cleanupStatus})")
          }
        }
      }
    }
  }
}
