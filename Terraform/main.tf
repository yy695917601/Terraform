provider "aws" {
  region = "us-east-1"
}

# S3 Bucket with ACLs disabled (modern AWS configuration)
resource "aws_s3_bucket" "temperature_files" {
  bucket = "temperature-file-bucket-2025"
  force_destroy = true

  tags = {
    Name = "Temperature Files Bucket"
  }
}

# Set bucket ownership controls (required for disabling ACLs)
resource "aws_s3_bucket_ownership_controls" "temperature_files" {
  bucket = aws_s3_bucket.temperature_files.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# IAM Role for Glue Jobs
resource "aws_iam_role" "glue_role" {
  name = "GlueExecutionRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "glue.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "glue_service" {
  role       = aws_iam_role.glue_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSGlueServiceRole"
}

resource "aws_iam_role_policy" "glue_s3_access" {
  name = "GlueS3Access"
  role = aws_iam_role.glue_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:ListBucket",
          "s3:DeleteObject"
        ]
        Effect   = "Allow"
        Resource = [
          aws_s3_bucket.temperature_files.arn,
          "${aws_s3_bucket.temperature_files.arn}/*"
        ]
      }
    ]
  })
}

# AWS Glue Jobs (with corrected resource names)
resource "aws_glue_job" "clean_data_job" {
  name     = "clean-data-job"
  role_arn = aws_iam_role.glue_role.arn
  glue_version = "3.0"
  worker_type  = "G.1X"
  number_of_workers = 2

  command {
    name            = "glueetl"
    script_location = "s3://${aws_s3_bucket.temperature_files.bucket}/scripts/clean_data_job.py"
    python_version  = "3"
  }

  default_arguments = {
    "--job-language" = "python"
    "--TempDir"      = "s3://${aws_s3_bucket.temperature_files.bucket}/temp/"
    "--enable-metrics" = "true"
  }
}

resource "aws_glue_job" "aggregate_data_job" {
  name              = "AggregateDataJob"
  role_arn          = aws_iam_role.glue_role.arn
  glue_version      = "3.0"
  worker_type       = "G.1X"
  number_of_workers = 2

  command {
    name            = "glueetl"
    script_location = "s3://${aws_s3_bucket.temperature_files.bucket}/scripts/aggregate_job.py"
    python_version  = "3"
  }

  default_arguments = {
    "--job-language" = "python"
    "--TempDir"      = "s3://${aws_s3_bucket.temperature_files.bucket}/temp/"
  }
}

# SageMaker IAM Role with expanded permissions
resource "aws_iam_role" "sagemaker_role" {
  name = "SageMakerExecutionRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "sagemaker.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "sagemaker_full_access" {
  role       = aws_iam_role.sagemaker_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSageMakerFullAccess"
}

resource "aws_iam_role_policy_attachment" "s3_access" {
  role       = aws_iam_role.sagemaker_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonS3FullAccess"
}

resource "aws_iam_policy" "sagemaker_user_policy" {
  name = "SageMakerModelPermissions"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "sagemaker:CreateModel",
          "sagemaker:CreateEndpointConfig",
          "sagemaker:CreateEndpoint",
          "sagemaker:Describe*",
          "sagemaker:UpdateEndpoint",
          "sagemaker:DeleteEndpoint",
          "sagemaker:List*"
        ],
        Resource = "*"
      },
      {
        Effect = "Allow",
        Action = "iam:PassRole",
        Resource = "arn:aws:iam::652286700333:role/sagemaker_execution_role"
      }
    ]
  })
}

resource "aws_iam_user_policy" "fileupload_stepfunctions_policy" {
  name = "AllowStepFunctionsCreation"
  user = "fileupload"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "states:CreateStateMachine",
          "states:UpdateStateMachine",
          "states:TagResource",
          "states:DescribeStateMachine",
          "states:DeleteStateMachine",
          "states:ListTagsForResource"
        ],
        Resource = "arn:aws:states:us-east-1:652286700333:stateMachine:*"
      },
      {
        Effect = "Allow",
        Action = "iam:PassRole",
        Resource = aws_iam_role.sfn_execution_role.arn
      }
    ]
  })
}

resource "aws_iam_user_policy_attachment" "attach_sagemaker_user_policy" {
  user       = "fileupload"
  policy_arn = aws_iam_policy.sagemaker_user_policy.arn
}

# SageMaker Notebook Instance (simplified without lifecycle config)
resource "aws_sagemaker_notebook_instance" "temperature_notebook" {
  name          = "temperature-analysis-notebook"
  role_arn      = aws_iam_role.sagemaker_role.arn
  instance_type = "ml.t2.medium"

  tags = {
    Name = "Temperature Analysis"
  }
}

# IAM Role for Step Function to run SageMaker training jobs
resource "aws_iam_role" "sfn_execution_role" {
  name = "sfn_execution_role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Principal = {
          Service = "states.amazonaws.com"
        },
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "sfn_policy" {
  name = "sfn_sagemaker_policy"
  role = aws_iam_role.sfn_execution_role.id

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "sagemaker:CreateTrainingJob",
          "sagemaker:DescribeTrainingJob",
          "sagemaker:StopTrainingJob",
          "sagemaker:AddTags"
        ],
        Resource = "*"
      },
      {
        Effect = "Allow",
        Action = "iam:PassRole",
        Resource = aws_iam_role.sagemaker_role.arn
      },
      {
        Effect = "Allow",
        Action = [
          "events:PutRule",
          "events:PutTargets",
          "events:DescribeRule",
          "events:DeleteRule",
          "events:RemoveTargets"
        ],
        Resource = "*"
      }
    ]
  })
}

# 6. SageMaker Training Job
locals {
  training_job_name = "TempModelTraining-${formatdate("YYYYMMDDhhmmss", timestamp())}"

  sfn_definition_obj = {
    StartAt = "TrainModel",
    States = {
      TrainModel = {
        Type     = "Task",
        Resource = "arn:aws:states:::sagemaker:createTrainingJob.sync",
        Parameters = {
          TrainingJobName = local.training_job_name,
          AlgorithmSpecification = {
            TrainingImage     = "382416733822.dkr.ecr.us-east-1.amazonaws.com/linear-learner:latest",
            TrainingInputMode = "File"
          },
          RoleArn = aws_iam_role.sagemaker_role.arn,
          InputDataConfig = [
            {
              ChannelName = "train",
              ContentType = "text/csv",
              DataSource = {
                S3DataSource = {
                  S3DataType = "S3Prefix",
                  S3Uri      = "s3://${aws_s3_bucket.temperature_files.bucket}/processed/",
                  S3DataDistributionType = "FullyReplicated"
                }
              }
            }
          ],
          OutputDataConfig = {
            S3OutputPath = "s3://${aws_s3_bucket.temperature_files.bucket}/model-output/"
          },
          ResourceConfig = {
            InstanceType     = "ml.m5.large",
            InstanceCount    = 1,
            VolumeSizeInGB   = 5
          },
          StoppingCondition = {
            MaxRuntimeInSeconds = 600
          },
          HyperParameters = {
            predictor_type      = "regressor",
            mini_batch_size     = "5", 
            feature_dim         = "2"    
          }
        },
        End = true
      }
    }
  }
  
  sfn_definition = jsonencode(local.sfn_definition_obj)
}
resource "aws_sfn_state_machine" "sagemaker_train_job" {
  name     = "SageMakerTrainModel"
  role_arn = aws_iam_role.sfn_execution_role.arn
  definition = local.sfn_definition
}

# 7. SageMaker Endpoint
resource "aws_sagemaker_model" "model" {
  name               = "TempPredictionModel"
  execution_role_arn = aws_iam_role.sagemaker_role.arn
  primary_container {
    image          = "382416733822.dkr.ecr.us-east-1.amazonaws.com/linear-learner:latest"
    model_data_url = "s3://${aws_s3_bucket.temperature_files.bucket}/model-output/TempModelTraining-20250810031159/output/model.tar.gz"
  }
}

resource "aws_sagemaker_endpoint_configuration" "endpoint_config" {
  name = "TempPredictionEndpointConfig"
  production_variants {
    variant_name           = "AllTraffic"
    model_name             = aws_sagemaker_model.model.name
    initial_instance_count = 1
    instance_type          = "ml.m5.large"
  }
}

resource "aws_sagemaker_endpoint" "endpoint" {
  name = "TempPredictionEndpoint"
  endpoint_config_name = aws_sagemaker_endpoint_configuration.endpoint_config.name
}
# Outputs
output "s3_bucket_name" {
  value = aws_s3_bucket.temperature_files.bucket
}

output "sagemaker_notebook_name" {
  value = aws_sagemaker_notebook_instance.temperature_notebook.name
}