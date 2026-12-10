pipeline {
    agent any

    parameters {
        string(name: 'DEPLOY_VERSION', defaultValue: 'v2.0', description: 'Release version label to deploy via ArgoCD')
    }

    stages {
        stage('Checkout Code') {
            steps {
                git branch: 'main', url: 'https://github.com/neerajyadav102000-dotcom/K8s-labs.git'
            }
        }

        stage('Update GitOps Manifest') {
            steps {
                sh """
                    sed -i 's|value: "CI/CD.*|value: "CI/CD ${params.DEPLOY_VERSION}: Pathnex App Deployed via Jenkins + ArgoCD!"|' gitops-app/nodejs-jenkins.yaml
                    git diff gitops-app/nodejs-jenkins.yaml
                """
            }
        }

        stage('Push to GitHub (Trigger ArgoCD)') {
            steps {
                withCredentials([usernamePassword(credentialsId: 'github-pat', usernameVariable: 'GIT_USER', passwordVariable: 'GIT_PASS')]) {
                    sh '''
                        git config user.name "Neeraj Yadav"
                        git config user.email "neerajyadav102000@gmail.com"
                        git add gitops-app/nodejs-jenkins.yaml
                        git diff --cached --quiet || git commit -m "CI: Update nodejs-jenkins to ${DEPLOY_VERSION}"
                        git push https://${GIT_USER}:${GIT_PASS}@github.com/neerajyadav102000-dotcom/K8s-labs.git HEAD:main
                    '''
                }
            }
        }
    }
}
