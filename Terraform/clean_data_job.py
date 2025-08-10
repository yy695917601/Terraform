import sys
from pyspark.context import SparkContext
from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.utils import getResolvedOptions

# Arguments passed from Glue Job configuration
args = getResolvedOptions(sys.argv, ['JOB_NAME'])

# Spark & Glue context
sc = SparkContext()
glueContext = GlueContext(sc)
spark = glueContext.spark_session

job = Job(glueContext)
job.init(args['JOB_NAME'], args)

# Read CSV file from S3
input_path = "s3://temperature-file-bucket-2025/raw/temperature.csv"
df = spark.read.option("header", "true").csv(input_path)

# Drop rows with null values
cleaned_df = df.na.drop()

# Write cleaned data to S3 in Parquet format
output_path = "s3://temperature-file-bucket-2025/cleaned/"
cleaned_df.write.mode("overwrite").parquet(output_path)

# Commit job
job.commit()