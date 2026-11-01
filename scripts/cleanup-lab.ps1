# Remove the separately-created peering connection first, then delete the CloudFormation stack.
# Run from the repository root after saving all required evidence.
# Requires AWS CLI v2 credentials for the same account and Region used for deployment.

[CmdletBinding()]
param(
    [string]$Region = 'ap-south-1',
    [string]$StackName = 'ewb-vpc-peering-lab',
    [string]$PeeringIdFile = (Join-Path (Get-Location) 'peering-id.txt')
)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    throw 'AWS CLI v2 was not found. Install/configure it before running cleanup.'
}

function Invoke-AwsJson {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)
    $raw = & aws @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "AWS CLI command failed: aws $($Arguments -join ' ')"
    }
    if ([string]::IsNullOrWhiteSpace(($raw -join ''))) { return $null }
    return (($raw -join "`n") | ConvertFrom-Json)
}

# Confirm the active identity/Region before deleting anything.
$caller = Invoke-AwsJson -Arguments @('sts','get-caller-identity','--region',$Region,'--output','json')
Write-Host "AWS account: $($caller.Account) | Region: $Region"

$stack = $null
$describeOutput = & aws cloudformation describe-stacks --stack-name $StackName --region $Region --output json 2>&1
if ($LASTEXITCODE -eq 0) {
    $stackResult = (($describeOutput -join "`n") | ConvertFrom-Json)
    if ($stackResult.Stacks -and $stackResult.Stacks.Count -gt 0) {
        $stack = $stackResult.Stacks[0]
    }
} else {
    $describeMessage = $describeOutput -join "`n"
    if ($describeMessage -notmatch 'does not exist|ValidationError') {
        throw "Unable to inspect CloudFormation stack: $describeMessage"
    }
}

$peeringIds = @()
if (Test-Path -LiteralPath $PeeringIdFile) {
    $savedId = (Get-Content -LiteralPath $PeeringIdFile -Raw).Trim()
    if ($savedId -match '^pcx-[0-9a-f]+$') { $peeringIds += $savedId }
}

# Also discover peering connections from the stack VPC IDs in case the local ID file is missing.
if ($stack) {
    $outputMap = @{}
    foreach ($item in $stack.Outputs) { $outputMap[$item.OutputKey] = $item.OutputValue }
    if ($outputMap['VpcAId'] -and $outputMap['VpcBId']) {
        $connections = Invoke-AwsJson -Arguments @(
            'ec2','describe-vpc-peering-connections','--region',$Region,
            '--filters',
            "Name=requester-vpc-info.vpc-id,Values=$($outputMap['VpcAId'])",
            "Name=accepter-vpc-info.vpc-id,Values=$($outputMap['VpcBId'])",
            '--output','json'
        )
        foreach ($connection in $connections.VpcPeeringConnections) {
            if ($connection.Status.Code -in @('active','pending-acceptance','provisioning')) {
                $peeringIds += $connection.VpcPeeringConnectionId
            }
        }
    }
}

$peeringIds = @($peeringIds | Sort-Object -Unique)
foreach ($peeringId in $peeringIds) {
    $details = Invoke-AwsJson -Arguments @(
        'ec2','describe-vpc-peering-connections','--region',$Region,
        '--vpc-peering-connection-ids',$peeringId,'--output','json'
    )
    if (-not $details.VpcPeeringConnections -or $details.VpcPeeringConnections.Count -eq 0) {
        Write-Host "Peering connection $peeringId is already absent."
        continue
    }
    $state = $details.VpcPeeringConnections[0].Status.Code
    if ($state -eq 'deleted') {
        Write-Host "Peering connection $peeringId is already deleted."
        continue
    }
    if ($state -in @('active','pending-acceptance','provisioning')) {
        Write-Host "Deleting VPC peering connection $peeringId before VPC teardown ..."
        $null = Invoke-AwsJson -Arguments @(
            'ec2','delete-vpc-peering-connection','--region',$Region,
            '--vpc-peering-connection-id',$peeringId,'--output','json'
        )
        $peeringDeleted = $false
        for ($attempt = 1; $attempt -le 18; $attempt++) {
            Start-Sleep -Seconds 5
            $check = Invoke-AwsJson -Arguments @(
                'ec2','describe-vpc-peering-connections','--region',$Region,
                '--vpc-peering-connection-ids',$peeringId,'--output','json'
            )
            if (-not $check.VpcPeeringConnections -or $check.VpcPeeringConnections[0].Status.Code -eq 'deleted') {
                $peeringDeleted = $true
                break
            }
            Write-Host "  Peering state: $($check.VpcPeeringConnections[0].Status.Code)"
        }
        if (-not $peeringDeleted) { throw "Peering connection $peeringId did not reach Deleted state." }
        Write-Host "Peering connection $peeringId is deleted."
    } else {
        Write-Warning "Peering connection $peeringId is in state '$state'; inspect it manually before stack deletion."
        throw "Cannot safely continue while peering connection $peeringId is in state '$state'."
    }
}

if ($stack) {
    Write-Host "Deleting CloudFormation stack $StackName ..."
    & aws cloudformation delete-stack --stack-name $StackName --region $Region
    if ($LASTEXITCODE -ne 0) { throw 'CloudFormation delete-stack request failed.' }
    & aws cloudformation wait stack-delete-complete --stack-name $StackName --region $Region
    if ($LASTEXITCODE -ne 0) { throw 'CloudFormation stack deletion did not complete successfully.' }
    Write-Host 'CloudFormation stack deletion completed.'
} else {
    Write-Host "CloudFormation stack $StackName was not found."
}

# Verify that no resources carrying this lab's project tag remain.
$remaining = Invoke-AwsJson -Arguments @(
    'resourcegroupstaggingapi','get-resources','--region',$Region,
    '--tag-filters','Key=Project,Values=EWB-VPC-Peering','--output','json'
)
$remainingResources = @($remaining.ResourceTagMappingList)
if ($remainingResources.Count -gt 0) {
    Write-Warning 'Some tagged resources remain. Review these ARNs before considering cleanup complete:'
    $remainingResources | ForEach-Object { Write-Warning $_.ResourceARN }
    throw 'Cleanup verification found remaining tagged resources.'
}

if (Test-Path -LiteralPath $PeeringIdFile) {
    Remove-Item -LiteralPath $PeeringIdFile -Force
}
Write-Host 'Cleanup verification passed: no resources with Project=EWB-VPC-Peering remain.'
Write-Host 'If the lab key pair is no longer needed, remove it separately in EC2 > Key pairs and securely delete the local PEM file.'
