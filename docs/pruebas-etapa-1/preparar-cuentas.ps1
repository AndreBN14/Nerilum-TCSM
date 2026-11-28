#requires -Version 5.1
# Inicia sesión con dos cuentas de prueba y guarda SOLO sus access tokens,
# protegidos con DPAPI para el usuario de Windows actual, fuera del repositorio.
$ErrorActionPreference = 'Stop'

$supabaseUrl = (Read-Host 'URL del proyecto Supabase usado por Render (https://...supabase.co)').Trim().TrimEnd('/')
if ($supabaseUrl -notmatch '^https://[a-z0-9-]+\.supabase\.co$') {
    throw 'Se requiere una URL HTTPS del proyecto Supabase, sin rutas ni parámetros.'
}
$publishableKey = (Read-Host 'Clave publicable de ese proyecto (sb_publishable_...)').Trim()
if (-not $publishableKey.StartsWith('sb_publishable_')) {
    throw 'Usa exclusivamente la clave sb_publishable_ de este proyecto; nunca service_role ni sb_secret.'
}

$tempParent = Join-Path $env:LOCALAPPDATA 'Temp'
if (-not (Test-Path -LiteralPath $tempParent)) {
    throw "No existe el directorio temporal esperado: $tempParent"
}
$destination = Join-Path $tempParent 'opencode'
if (-not (Test-Path -LiteralPath $destination)) {
    New-Item -ItemType Directory -Path $destination | Out-Null
}

foreach ($account in @('a', 'b')) {
    $email = (Read-Host "Correo de la cuenta de prueba $($account.ToUpperInvariant())").Trim()
    if ($email -notmatch '^[^@\s]+@[^@\s]+$') {
        throw "Correo de la cuenta $account no válido."
    }
    $securePassword = Read-Host "Contraseña de la cuenta $($account.ToUpperInvariant()) (no se muestra)" -AsSecureString
    $password = [System.Net.NetworkCredential]::new('', $securePassword).Password
    try {
        $payload = @{ email = $email; password = $password } | ConvertTo-Json -Compress
        $session = Invoke-RestMethod -Method Post `
            -Uri "$supabaseUrl/auth/v1/token?grant_type=password" `
            -ContentType 'application/json' `
            -Headers @{ apikey = $publishableKey } `
            -Body $payload -TimeoutSec 30
        if (-not $session.access_token) {
            throw 'Supabase no devolvió un access_token.'
        }
        $tokenFile = Join-Path $destination "nerilum-token-$account.dpapi"
        ConvertTo-SecureString -String $session.access_token -AsPlainText -Force |
            ConvertFrom-SecureString | Set-Content -LiteralPath $tokenFile -Encoding Ascii
        "Cuenta $($account.ToUpperInvariant()): token cifrado en $tokenFile (válido aprox. $($session.expires_in) s)."
    } catch {
        # No imprimir ni registrar el cuerpo de la petición ni las credenciales.
        throw "No se pudo iniciar sesión con la cuenta $($account.ToUpperInvariant()). Comprueba proyecto, correo, contraseña y confirmación del correo."
    } finally {
        $password = $null
        $payload = $null
        $session = $null
        $securePassword = $null
    }
}

'Ambos archivos están listos. Comunica únicamente que terminaste; no copies su contenido al chat.'
