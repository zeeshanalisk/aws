# Create/accept VPC peering and add the three workbook routes.
# Run after recording the baseline test. Requires AWS CLI v2 and PowerShell.

$ErrorActionPreference = 'Stop'
$Region = 'ap-south-1'
$StackName = 'ewb-vpc-peering-lab'
$PeeringIdFile = Join-Path (Get-Location) 'peering-id.txt'

function Invoke-AwsJson {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)
    $raw = & aws @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "AWS CLI command failed: aws $($Arguments -join ' ')"
    }
    if ([string]::IsNullOrWhiteSpace(($raw -join ''))) {
        return $null
    }
    $jsonText = $raw -join "`n"
    return ($jsonText | ConvertFrom-Json)
}

Write-Host "Reading CloudFormation outputs from $StackName in $Region ..."
$stack = Invoke-AwsJson -Arguments @('cloudformation','describe-stacks','--stack-name',$StackName,'--region',$Region,'--output','json')
if (-not $stack.Stacks -or $stack.Stacks.Count -lt 1) {
    throw "CloudFormation stack '$StackName' was not found."
}
if ($stack.Stacks[0].StackStatus -ne 'CREATE_COMPLETE' -and $stack.Stacks[0].StackStatus -ne 'UPDATE_COMPLETE') {
    throw "Stack is not ready. Current status: $($stack.Stacks[0].StackStatus)"
}

$outputs = @{}
foreach ($item in $stack.Stacks[0].Outputs) { $outputs[$item.OutputKey] = $item.OutputValue }
$VpcA = $outputs['VpcAId']
$VpcB = $outputs['VpcBId']
$RtAPrivate = $outputs['RouteTableAPrivateId']
$RtBPrivate = $outputs['RouteTableBPrivateId']
$RtAPublic = $outputs['RouteTableAPublicId']
$StudentName = $outputs['StudentName']
foreach ($required in @('VpcAId','VpcBId','RouteTableAPrivateId','RouteTableBPrivateId','RouteTableAPublicId','StudentName')) {
    if (-not $outputs[$required]) { throw "Missing CloudFormation output: $required" }
}

Write-Host "Looking for an existing VPC A-to-VPC B peering connection ..."
$peeringList = Invoke-AwsJson -Arguments @(
    'ec2','describe-vpc-peering-connections','--region',$Region,
    '--filters',"Name=requester-vpc-info.vpc-id,Values=$VpcA", "Name=accepter-vpc-info.vpc-id,Values=$VpcB",
    '--output','json'
)
$usable = @($peeringList.VpcPeeringConnections | Where-Object {
    $_.Status.Code -eq 'active' -or $_.Status.Code -eq 'pending-acceptance'
}) | Select-Object -First 1

if ($usable) {
    $PeeringId = $usable.VpcPeeringConnectionId
    Write-Host "Reusing peering connection $PeeringId ($($usable.Status.Code))."
    if ($usable.Status.Code -eq 'pending-acceptance') {
        Write-Host 'Accepting the existing pending request ...'
        $null = Invoke-AwsJson -Arguments @(
            'ec2','accept-vpc-peering-connection','--region',$Region,
            '--vpc-peering-connection-id',$PeeringId,'--output','json'
        )
    }
} else {
    Write-Host 'Creating a new peering request ...'
    $created = Invoke-AwsJson -Arguments @(
        'ec2','create-vpc-peering-connection','--region',$Region,
        '--vpc-id',$VpcA,'--peer-vpc-id',$VpcB,'--output','json'
    )
    $PeeringId = $created.VpcPeeringConnection.VpcPeeringConnectionId
    if (-not $PeeringId) { throw 'AWS did not return a VPC peering connection ID.' }
    Write-Host "Created $PeeringId. Accepting the request ..."
    $null = Invoke-AwsJson -Arguments @(
        'ec2','accept-vpc-peering-connection','--region',$Region,
        '--vpc-peering-connection-id',$PeeringId,'--output','json'
    )
}

Write-Host 'Waiting for the peering connection to become active ...'
$active = $false
for ($attempt = 1; $attempt -le 18; $attempt++) {
    Start-Sleep -Seconds 5
    $status = Invoke-AwsJson -Arguments @(
        'ec2','describe-vpc-peering-connections','--region',$Region,
        '--vpc-peering-connection-ids',$PeeringId,'--output','json'
    )
    $code = $status.VpcPeeringConnections[0].Status.Code
    Write-Host "  Status: $code"
    if ($code -eq 'active') { $active = $true; break }
    if ($code -in @('failed','rejected','deleted','expired')) {
        throw "Peering connection entered terminal state: $code"
    }
}
if (-not $active) { throw "Peering connection $PeeringId did not become active in the allotted checks." }

# Add identifying tags to the peering connection for easier resource inventory.
& aws ec2 create-tags --region $Region --resources $PeeringId --tags 'Key=Name,Value=ewb-a-b-peer' 'Key=Project,Value=EWB-VPC-Peering' "Key=Student,Value=$StudentName"
if ($LASTEXITCODE -ne 0) { throw 'Could not tag the peering connection.' }

function Ensure-PeeringRoute {
    param(
        [Parameter(Mandatory = $true)][string]$RouteTableId,
        [Parameter(Mandatory = $true)][string]$Destination,
        [Parameter(Mandatory = $true)][string]$ConnectionId
    )
    $routes = Invoke-AwsJson -Arguments @(
        'ec2','describe-route-tables','--region',$Region,
        '--route-table-ids',$RouteTableId,'--output','json'
    )
    $existing = $routes.RouteTables[0].Routes | Where-Object { $_.DestinationCidrBlock -eq $Destination } | Select-Object -First 1
    if ($existing -and $existing.VpcPeeringConnectionId -eq $ConnectionId -and $existing.State -ne 'blackhole') {
        Write-Host "Route already correct: $RouteTableId -> $Destination"
        return
    }
    if ($existing) {
        Write-Host "Replacing route: $RouteTableId -> $Destination"
        $null = Invoke-AwsJson -Arguments @(
            'ec2','replace-route','--region',$Region,'--route-table-id',$RouteTableId,
            '--destination-cidr-block',$Destination,'--vpc-peering-connection-id',$ConnectionId
        )
    } else {
        Write-Host "Creating route: $RouteTableId -> $Destination"
        $null = Invoke-AwsJson -Arguments @(
            'ec2','create-route','--region',$Region,'--route-table-id',$RouteTableId,
            '--destination-cidr-block',$Destination,'--vpc-peering-connection-id',$ConnectionId
        )
    }
}

Ensure-PeeringRoute -RouteTableId $RtAPrivate -Destination '10.20.0.0/16' -ConnectionId $PeeringId
Ensure-PeeringRoute -RouteTableId $RtBPrivate -Destination '10.10.0.0/16' -ConnectionId $PeeringId
Ensure-PeeringRoute -RouteTableId $RtAPublic -Destination '10.20.0.0/16' -ConnectionId $PeeringId

Set-Content -Path $PeeringIdFile -Value $PeeringId -NoNewline
Write-Host ''
Write-Host "Peering is ACTIVE: $PeeringId"
Write-Host "Connection ID saved locally to: $PeeringIdFile"
Write-Host 'Verify all three route tables in the VPC console before running connectivity tests.'
