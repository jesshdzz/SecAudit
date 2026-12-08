#!/usr/bin/perl
# gui/auditor_gui.pl — Interfaz gráfica de SecAudit (Perl-Tk).
#
# Lista los módulos de auditor.sh, ejecuta los marcados (con pkexec si no se
# es root), carga results.tsv y muestra hallazgos filtrables, puntaje,
# gráficas por severidad y por módulo, y exportación a CSV/TSV.
#
# Uso:  perl gui/auditor_gui.pl
use strict;
use warnings;
use utf8;
use FindBin qw($RealBin);
use File::Basename qw(dirname);
use Encode qw(decode encode);
use POSIX qw(setlocale LC_NUMERIC);
use Tk;
use Tk::ROText;
use Tk::HList;
use Tk::NoteBook;
use Tk::ProgressBar;
use Tk::Optionmenu;

my $ROOT        = dirname($RealBin);    # ruta absoluta, sin '..'
my $AUDITOR     = "$ROOT/auditor.sh";
my $RESULTS_DIR = "$ROOT/reports";

my @CAMPOS = qw(id modulo severidad estado titulo detalle sugerencia);
my @SEVERIDADES = (
    [ 'CRITICA', '#c0392b' ],
    [ 'ALTA',    '#e67e22' ],
    [ 'MEDIA',   '#f1c40f' ],
    [ 'BAJA',    '#3498db' ],
);
my @ESTADOS = ( [ 'FAIL', '#c0392b' ], [ 'WARN', '#f1c40f' ], [ 'OK', '#27ae60' ], [ 'SKIP', '#95a5a6' ] );
my @PALETA = ( '#3498db', '#e67e22', '#27ae60', '#9b59b6', '#f1c40f',
    '#e74c3c', '#1abc9c', '#34495e', '#95a5a6' );

my @RESULTS;                  # arrayrefs de 7 campos
my %RESUMEN;                  # clave => valor de summary.txt
my @MODULOS;                  # [ NN, nombre, título ]
my %sel;                      # NN => 1/0
my $progreso = 0;
my $status   = '';
my $filtro_sev = 'Todas';
my $filtro_mod = 'Todos';
my $filtro_orden = 'Estado';
my ( $sug_sev, $sug_mod, $sug_orden ) = ( 'Todas', 'Todos', 'Severidad' );

# Criterios de "Ordenar por" (reciben dos filas); el empate se resuelve por ID.
my %RANGO = ( CRITICA => 0, ALTA => 1, MEDIA => 2, BAJA => 3, FAIL => 0, WARN => 1, OK => 2, SKIP => 3 );
my %ORDEN = (
    'Severidad' => sub { $RANGO{ $_[0][2] } <=> $RANGO{ $_[1][2] } || $RANGO{ $_[0][3] } <=> $RANGO{ $_[1][3] } },
    'Estado'    => sub { $RANGO{ $_[0][3] } <=> $RANGO{ $_[1][3] } || $RANGO{ $_[0][2] } <=> $RANGO{ $_[1][2] } },
    'Módulo'    => sub { $_[0][1] cmp $_[1][1] || $RANGO{ $_[0][2] } <=> $RANGO{ $_[1][2] } },
    'ID'        => sub { 0 },
);

# id => URL "Saber más" (gui/referencias.tsv). Solo https: se abre con xdg-open.
my %REF;
if ( open( my $fh, '<', "$RealBin/referencias.tsv" ) ) {
    while (<$fh>) {
        chomp;
        my ( $id, $url ) = split /\t/;
        $REF{$id} = $url if !/^#/ && defined $url && $url =~ m{^https://\S+$};
    }
    close $fh;
}

my $mw = MainWindow->new( -title => 'SecAudit — Auditor de seguridad' );
$mw->geometry('1000x650');
# Tk activa el locale del sistema: con es_* los decimales salen como "2,5" y Tk trunca coordenadas.
setlocale( LC_NUMERIC, 'C' );

# --- Menú -------------------------------------------------------------------
my $menu    = $mw->Menu;
my $archivo = $menu->Menu( -tearoff => 0 );
$menu->add( 'cascade', -label => 'Archivo', -menu => $archivo );
$archivo->add( 'command', -label => 'Abrir resultados…', -command => \&abrir_resultados );
$archivo->add( 'command', -label => 'Exportar vista…',   -command => \&exportar );
$archivo->add('separator');
$archivo->add( 'command', -label => 'Salir', -command => sub { $mw->destroy } );
$mw->configure( -menu => $menu );

# --- Panel izquierdo --------------------------------------------------------
my $izq = $mw->Frame->pack( -side => 'left', -fill => 'y', -padx => 8, -pady => 8 );
$izq->Label( -text => 'Módulos', -font => [ 'Helvetica', 11, 'bold' ] )
    ->pack( -anchor => 'w' );

cargar_modulos();
for my $m (@MODULOS) {
    $sel{ $m->[0] } = 1;
    $izq->Checkbutton( -text => "$m->[0]  $m->[2]", -variable => \$sel{ $m->[0] } )
        ->pack( -anchor => 'w' );
}

my $btn = $izq->Button( -text => 'Ejecutar auditoría', -command => \&ejecutar )
    ->pack( -fill => 'x', -pady => 8 );
$btn->configure( -state => 'disabled' ) unless @MODULOS;

$izq->ProgressBar(
    -from   => 0,
    -to     => 100,
    -variable => \$progreso,
    -length => 180,
    -width  => 16,
    -colors => [ 0, '#27ae60' ],
)->pack( -pady => 4 );
$izq->Label( -textvariable => \$status, -justify => 'left', -wraplength => 200 )
    ->pack( -anchor => 'w' );

$izq->Label( -text => 'Puntaje', -font => [ 'Helvetica', 11, 'bold' ] )
    ->pack( -anchor => 'w', -pady => [ 12, 0 ] );
my $lbl_puntaje = $izq->Label( -text => '—', -font => [ 'Helvetica', 28, 'bold' ] )
    ->pack( -anchor => 'w' );

my $btn_reporte = $izq->Button( -text => 'Abrir reporte', -command => \&abrir_reporte,
    -state => 'disabled' )->pack( -fill => 'x', -pady => 8 );
actualizar_boton_reporte();

# --- Panel derecho ----------------------------------------------------------
my $nb = $mw->NoteBook->pack( -side => 'left', -fill => 'both', -expand => 1,
    -padx => 8, -pady => 8 );
my $p_hall = $nb->add( 'hallazgos', -label => 'Hallazgos' );
my $p_sug  = $nb->add( 'sugerencias', -label => 'Sugerencias' );
my $p_graf = $nb->add( 'graficas',  -label => 'Gráficas' );
my $p_sal  = $nb->add( 'salida',    -label => 'Salida' );

# Hallazgos
my $filtros = $p_hall->Frame->pack( -side => 'top', -fill => 'x', -pady => 4 );
$filtros->Label( -text => 'Severidad:' )->pack( -side => 'left' );
$filtros->Optionmenu(
    -options  => [ 'Todas', map { $_->[0] } @SEVERIDADES ],
    -variable => \$filtro_sev,
    -command  => \&refrescar_tabla,
)->pack( -side => 'left', -padx => 6 );
$filtros->Label( -text => 'Módulo:' )->pack( -side => 'left' );
my $om_mod = $filtros->Optionmenu(
    -options  => ['Todos'],
    -variable => \$filtro_mod,
    -command  => \&refrescar_tabla,
)->pack( -side => 'left', -padx => 6 );
$filtros->Label( -text => 'Ordenar por:' )->pack( -side => 'left' );
$filtros->Optionmenu(
    -options  => [ 'Severidad', 'Estado', 'Módulo', 'ID' ],
    -variable => \$filtro_orden,
    -command  => \&refrescar_tabla,
)->pack( -side => 'left', -padx => 6 );

my $detalle = $p_hall->Scrolled( 'ROText', -scrollbars => 'oe', -height => 6, -wrap => 'word' )
    ->pack( -side => 'bottom', -fill => 'x', -pady => 4 );
my $tabla = $p_hall->Scrolled(
    'HList',
    -header     => 1,
    -columns    => 5,
    -selectmode => 'browse',
    -scrollbars => 'osoe',
    -browsecmd  => \&mostrar_detalle,
)->pack( -side => 'top', -fill => 'both', -expand => 1 );
my $col = 0;
$tabla->header( 'create', $col++, -text => $_ ) for qw(ID Módulo Severidad Estado Título);

# Sugerencias
my $filtros_sug = $p_sug->Frame->pack( -side => 'top', -fill => 'x', -pady => 4 );
$filtros_sug->Label( -text => 'Severidad:' )->pack( -side => 'left' );
$filtros_sug->Optionmenu(
    -options  => [ 'Todas', map { $_->[0] } @SEVERIDADES ],
    -variable => \$sug_sev,
    -command  => \&refrescar_sugerencias,
)->pack( -side => 'left', -padx => 6 );
$filtros_sug->Label( -text => 'Módulo:' )->pack( -side => 'left' );
my $om_mod_sug = $filtros_sug->Optionmenu(
    -options  => ['Todos'],
    -variable => \$sug_mod,
    -command  => \&refrescar_sugerencias,
)->pack( -side => 'left', -padx => 6 );
$filtros_sug->Label( -text => 'Ordenar por:' )->pack( -side => 'left' );
$filtros_sug->Optionmenu(
    -options  => [ 'Severidad', 'Estado', 'Módulo', 'ID' ],
    -variable => \$sug_orden,
    -command  => \&refrescar_sugerencias,
)->pack( -side => 'left', -padx => 6 );
my $lbl_sug = $filtros_sug->Label( -foreground => '#666666' )->pack( -side => 'right' );

my $sug = $p_sug->Scrolled(
    'ROText',
    -scrollbars => 'oe',
    -wrap       => 'word',
    -padx       => 16,
    -pady       => 12,
    -background => 'white',
    -font       => [ 'Helvetica', 11 ],
    -spacing2   => 3,
)->pack( -fill => 'both', -expand => 1 );
$sug->tagConfigure( 'meta',   -foreground => '#666666', -font => [ 'Helvetica', 10 ] );
$sug->tagConfigure( 'titulo', -font => [ 'Helvetica', 13, 'bold' ], -spacing1 => 4, -spacing3 => 6 );
$sug->tagConfigure( 'cuerpo', -background => '#f3f5f8', -lmargin1 => 12, -lmargin2 => 12,
    -rmargin => 12 );
# Relleno vertical del recuadro con líneas finas: con -spacing1/3 el fondo de 'codigo' ocuparía ese hueco.
$sug->tagConfigure( 'relleno', -font => [ 'Helvetica', 4 ] );
$sug->tagConfigure( 'codigo', -font => [ 'Courier', 11 ], -background => '#dde3ea' );
$sug->tagConfigure( 'hueco',  -font => [ 'Helvetica', 14 ] );
$sug->tagConfigure( "sev_$_->[0]", -background => $_->[1], -font => [ 'Helvetica', 9, 'bold' ],
    -foreground => $_->[0] eq 'CRITICA' ? 'white' : 'black' ) for @SEVERIDADES;

# Gráficas
my ( $c_estado, $c_barras, $c_pastel, $c_puntaje_mod, $c_estado_mod ) = map {
    my $c = $p_graf->Canvas( -background => 'white', -highlightthickness => 1,
        -width => 200, -height => 120 );
    $c->Tk::bind( '<Configure>' => \&redibujar_graficas );
    $c;
} 1 .. 5;
$c_estado->grid(       -row => 0, -column => 0, -sticky => 'nsew', -padx => 4, -pady => 4 );
$c_barras->grid(       -row => 0, -column => 1, -sticky => 'nsew', -padx => 4, -pady => 4 );
$c_pastel->grid(       -row => 1, -column => 0, -sticky => 'nsew', -padx => 4, -pady => 4 );
$c_puntaje_mod->grid(  -row => 1, -column => 1, -sticky => 'nsew', -padx => 4, -pady => 4 );
$c_estado_mod->grid(   -row => 2, -column => 0, -columnspan => 2, -sticky => 'nsew', -padx => 4, -pady => 4 );
$p_graf->gridColumnconfigure( $_, -weight => 1 ) for 0 .. 1;
$p_graf->gridRowconfigure( $_, -weight => 1 ) for 0 .. 2;

# Salida
my $out = $p_sal->Scrolled( 'ROText', -scrollbars => 'osoe', -wrap => 'none' )
    ->pack( -fill => 'both', -expand => 1 );

$status = 'No se encontraron módulos (auditor.sh -l)' unless @MODULOS;

MainLoop;

# ---------------------------------------------------------------------------

# Obtiene [NN, nombre, título] de auditor.sh -l (no requiere root).
sub cargar_modulos {
    my $pid = open( my $fh, '-|', $AUDITOR, '-l' );
    unless ( defined $pid ) {
        $status = "No se pudo ejecutar $AUDITOR: $!";
        return;
    }
    while ( my $l = <$fh> ) {
        chomp $l;
        my @f = split /\t/, decode( 'UTF-8', $l ), -1;
        push @MODULOS, [ @f[ 0 .. 2 ] ] if @f == 3;
    }
    close $fh;
}

sub ejecutar {
    my @nums = grep { $sel{$_} } map { $_->[0] } @MODULOS;
    unless (@nums) {
        $status = 'Marca al menos un módulo';
        return;
    }
    my @cmd = ( $AUDITOR, '-m', join( ',', @nums ) );
    unshift @cmd, 'pkexec' if $> != 0;

    # stderr también, para ver errores de auditor.sh en la pestaña Salida.
    my $pid = open( my $fh, '-|', '/bin/sh', '-c', 'exec "$@" 2>&1', 'sh', @cmd );
    unless ( defined $pid ) {
        $status = "No se pudo ejecutar: $!";
        return;
    }

    $out->delete( '1.0', 'end' );
    $progreso = 0;
    $status   = 'Iniciando…';
    $btn->configure( -state => 'disabled' );
    $nb->raise('salida');

    my ( $buf, $ruta ) = ( '', undef );
    $mw->fileevent( $fh, 'readable', sub {
        my $n = sysread( $fh, $buf, 4096, length $buf );
        while ( $buf =~ s/\A([^\n]*\n)// ) {
            my $linea = decode( 'UTF-8', $1 );
            $out->insert( 'end', $linea );
            $out->see('end');
            if ( $linea =~ /^\[(\d+)\/(\d+)\]/ ) {
                $progreso = 100 * ( $1 - 1 ) / $2;
                $status   = "Ejecutando módulo $1 de $2…";
            }
            elsif ( $linea =~ /^RESULTS=(.+)$/ ) {
                $ruta = $1;
            }
        }
        return if $n;    # 0 = EOF, undef = error

        $mw->fileevent( $fh, 'readable', '' );
        close $fh;
        my $rc = $? >> 8;
        $btn->configure( -state => 'normal' );
        if ( $rc == 0 && defined $ruta ) {
            $progreso = 100;
            cargar_resultados($ruta);
        }
        elsif ( $rc == 126 ) { $status = 'Autenticación cancelada' }
        elsif ( $rc == 127 ) { $status = 'pkexec no autorizó o no pudo ejecutar auditor.sh' }
        else { $status = "auditor.sh terminó con código $rc (ver pestaña Salida)" }
    } );
}

sub abrir_resultados {
    my $f = $mw->getOpenFile(
        -initialdir => $RESULTS_DIR,
        -filetypes  => [ [ 'TSV', '.tsv' ], [ 'Todos', '*' ] ],
    );
    cargar_resultados($f) if $f;
}

sub cargar_resultados {
    my ($ruta) = @_;
    open( my $fh, '<:encoding(UTF-8)', $ruta ) or do {
        $status = "No se pudo abrir $ruta: $!";
        return;
    };
    @RESULTS = ();
    while (<$fh>) {
        chomp;
        my @f = split /\t/, $_, -1;
        push @RESULTS, \@f if @f == 7;
    }
    close $fh;
    $RESULTS_DIR = dirname($ruta);

    %RESUMEN = ();
    if ( open( my $sf, '<', "$RESULTS_DIR/summary.txt" ) ) {
        while (<$sf>) {
            chomp;
            my ( $k, $v ) = split /=/, $_, 2;
            $RESUMEN{$k} = $v if defined $v;
        }
        close $sf;
    }

    my %visto;
    my @mods = grep { !$visto{$_}++ } map { $_->[1] } @RESULTS;
    $filtro_mod = 'Todos';
    $om_mod->configure( -options => [ 'Todos', @mods ] );
    $sug_mod = 'Todos';
    $om_mod_sug->configure( -options => [ 'Todos', @mods ] );

    refrescar_tabla();
    refrescar_sugerencias();
    actualizar_puntaje();
    redibujar_graficas();
    actualizar_boton_reporte();
    $status = scalar(@RESULTS) . " checks cargados de $ruta";
    $nb->raise('hallazgos');
}

# Índices de @RESULTS que pasan ambos filtros, en el orden elegido (también para exportar).
sub filas_visibles {
    my $orden = $ORDEN{$filtro_orden};
    return sort { $orden->( $RESULTS[$a], $RESULTS[$b] ) || $RESULTS[$a][0] cmp $RESULTS[$b][0] } grep {
        ( $filtro_sev eq 'Todas' || $RESULTS[$_][2] eq $filtro_sev )
            && ( $filtro_mod eq 'Todos' || $RESULTS[$_][1] eq $filtro_mod )
    } 0 .. $#RESULTS;
}

sub refrescar_tabla {
    $tabla->delete('all');
    $detalle->delete( '1.0', 'end' );
    for my $i ( filas_visibles() ) {
        my $r = $RESULTS[$i];
        $tabla->add( $i, -text => $r->[0] );
        $tabla->itemCreate( $i, 1, -text => $r->[1] );
        $tabla->itemCreate( $i, 2, -text => $r->[2] );
        $tabla->itemCreate( $i, 3, -text => $r->[3] );
        $tabla->itemCreate( $i, 4, -text => $r->[4] );
    }
}

# Una tarjeta por hallazgo (FAIL/WARN) que pase los filtros, en el orden elegido.
sub refrescar_sugerencias {
    $sug->delete( '1.0', 'end' );
    my $orden = $ORDEN{$sug_orden};
    my @filas = sort { $orden->( $a, $b ) || $a->[0] cmp $b->[0] } grep {
        ( $_->[3] eq 'FAIL' || $_->[3] eq 'WARN' )
            && ( $sug_sev eq 'Todas' || $_->[2] eq $sug_sev )
            && ( $sug_mod eq 'Todos' || $_->[1] eq $sug_mod )
    } @RESULTS;
    $lbl_sug->configure( -text => @filas == 1 ? '1 sugerencia' : @filas . ' sugerencias' );

    for my $r (@filas) {
        $sug->insert( 'end',
            " $r->[2] ", "sev_$r->[2]",
            "   $r->[3]  ·  $r->[0]  ·  $r->[1]\n", 'meta',
            "$r->[4]\n", 'titulo',
            "\n", [ 'cuerpo', 'relleno' ] );
        # Lo que va entre comillas simples son comandos o líneas de configuración.
        my @partes = split /'([^']*)'/, $r->[6] eq '-' ? 'Sin sugerencia.' : $r->[6];
        $sug->insert( 'end', $partes[$_], $_ % 2 ? [ 'cuerpo', 'codigo' ] : 'cuerpo' ) for 0 .. $#partes;
        $sug->insert( 'end', "\n", 'cuerpo', "\n", [ 'cuerpo', 'relleno' ] );

        my $url = $REF{ $r->[0] } // url_busqueda("$r->[4] linux");
        $sug->windowCreate( 'end', -pady => 6, -window => $sug->Button(
            -text    => $REF{ $r->[0] } ? 'Saber más ↗' : 'Buscar en la web ↗',
            -font    => [ 'Helvetica', 10 ],
            -cursor  => 'hand2',
            -command => [ \&abrir_url, $url ],
        ) );
        $sug->insert( 'end', '  ' . ( $url =~ m{^https://([^/?#]+)} )[0] . "\n", 'meta', "\n", 'hueco' );
    }
    $sug->insert( 'end', 'No hay sugerencias con estos filtros.', 'meta' ) unless @filas;
}

sub mostrar_detalle {
    my ($i) = @_;
    my $r = $RESULTS[$i] or return;
    $detalle->delete( '1.0', 'end' );
    $detalle->insert( 'end', "Detalle:\n$r->[5]\n\nSugerencia:\n$r->[6]" );
}

# El puntaje lo calcula awk/stats.awk en summary.txt; aquí solo se muestra.
sub actualizar_puntaje {
    my $pts = $RESUMEN{score};
    unless ( defined $pts && $pts =~ /^\d+$/ ) {
        $lbl_puntaje->configure( -text => '—', -foreground => 'black' );
        return;
    }
    $lbl_puntaje->configure( -text => "$pts / 100", -foreground => color_puntaje($pts) );
}

sub color_puntaje { $_[0] >= 80 ? '#27ae60' : $_[0] >= 50 ? '#e67e22' : '#c0392b' }

sub redibujar_graficas {
    my ( %por_sev, %por_mod, @orden, %por_est, %por_mod_est, %visto, @todos );
    for my $r (@RESULTS) {
        $por_est{ $r->[3] }++;
        $por_mod_est{ $r->[1] }{ $r->[3] }++;
        push @todos, $r->[1] unless $visto{ $r->[1] }++;
        next unless $r->[3] eq 'FAIL' || $r->[3] eq 'WARN';
        $por_sev{ $r->[2] }++;
        push @orden, $r->[1] unless $por_mod{ $r->[1] }++;
    }
    dibujar_barras( $c_estado, 'Resultado de los checks',
        [ map { [ $_->[0], $por_est{ $_->[0] } || 0, $_->[1] ] } @ESTADOS ] );
    dibujar_barras( $c_barras, 'Hallazgos por severidad',
        [ map { [ $_->[0], $por_sev{ $_->[0] } || 0, $_->[1] ] } @SEVERIDADES ] );
    dibujar_pastel( $c_pastel, [ map { [ $_, $por_mod{$_} ] } @orden ] );

    dibujar_filas( $c_puntaje_mod, 'Puntaje por módulo', [
        map {
            my $s = $RESUMEN{"score_$_"};
            defined $s && $s =~ /^\d+$/ ? [ $_, [ [ $s, color_puntaje($s) ] ], $s ] : [ $_, [], '—' ]
        } @todos
    ], 100 );

    my ( $max, %total ) = 1;
    for my $m (@todos) {
        $total{$m} += $por_mod_est{$m}{$_} || 0 for map { $_->[0] } @ESTADOS;
        $max = $total{$m} if $total{$m} > $max;
    }
    dibujar_filas( $c_estado_mod, 'Estado por módulo', [
        map { my $m = $_; [ $m, [ map { [ $por_mod_est{$m}{ $_->[0] } || 0, $_->[1] ] } @ESTADOS ], $total{$m} ] } @todos
    ], $max, \@ESTADOS );
}

sub actualizar_boton_reporte {
    $btn_reporte->configure( -state => -f "$RESULTS_DIR/report.html" ? 'normal' : 'disabled' );
}

sub abrir_reporte { abrir_url("$RESULTS_DIR/report.html") }

sub abrir_url {
    # En segundo plano para no bloquear la GUI.
    system( '/bin/sh', '-c', 'xdg-open "$1" >/dev/null 2>&1 &', 'sh', $_[0] );
}

# Solo viaja el título del check (texto fijo del módulo), nunca el detalle con datos del equipo.
sub url_busqueda {
    ( my $q = encode( 'UTF-8', $_[0] ) ) =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
    return "https://duckduckgo.com/?q=$q";
}

sub exportar {
    my @filas = filas_visibles();
    unless (@filas) {
        $mw->messageBox( -message => 'No hay filas para exportar', -type => 'Ok' );
        return;
    }
    my $ruta = $mw->getSaveFile(
        -initialdir  => $RESULTS_DIR,
        -initialfile => 'hallazgos.csv',
        -filetypes   => [ [ 'CSV', '.csv' ], [ 'TSV', '.tsv' ] ],
    ) or return;
    open( my $fh, '>:encoding(UTF-8)', $ruta ) or do {
        $mw->messageBox( -message => "No se pudo escribir $ruta: $!", -type => 'Ok' );
        return;
    };

    my $csv = $ruta =~ /\.csv$/i;
    for my $campos ( \@CAMPOS, map { $RESULTS[$_] } @filas ) {
        if ($csv) {
            # Un ' inicial evita que la hoja de cálculo interprete fórmulas.
            my @q = map {
                my $v = $_;
                $v = "'$v" if $v =~ /^[=+\-@]/ && $v ne '-';
                $v =~ s/"/""/g;
                qq("$v");
            } @$campos;
            print $fh join( ',', @q ), "\n";
        }
        else { print $fh join( "\t", @$campos ), "\n" }
    }
    close $fh;
    $mw->messageBox( -message => 'Exportadas ' . scalar(@filas) . " filas a $ruta", -type => 'Ok' );
}

# Dibuja una gráfica de barras vertical. $datos = [ [nombre, valor, color], ... ]
sub dibujar_barras {
    my ( $c, $titulo, $datos ) = @_;
    $c->delete('all');

    my $w = $c->width;
    my $h = $c->height;
    return if $w < 50 || $h < 50;

    my ( $ml, $mr, $mt, $mb ) = ( 40, 20, 45, 40 );
    my $ancho_util = $w - $ml - $mr;
    my $alto_util  = $h - $mt - $mb;

    my $max = 1;
    for my $d (@$datos) { $max = $d->[1] if $d->[1] > $max }

    $c->createText( $w / 2, 14, -text => $titulo,
        -font => [ 'Helvetica', 12, 'bold' ] );

    # Ejes
    $c->createLine( $ml, $mt, $ml, $h - $mb, -fill => '#888' );
    $c->createLine( $ml, $h - $mb, $w - $mr, $h - $mb, -fill => '#888' );

    my $n     = @$datos;
    my $slot  = $ancho_util / $n;
    my $barra = $slot * 0.6;

    for my $i ( 0 .. $n - 1 ) {
        my ( $nombre, $valor, $color ) = @{ $datos->[$i] };
        my $x0 = $ml + $i * $slot + ( $slot - $barra ) / 2;
        my $x1 = $x0 + $barra;
        my $y1 = $h - $mb;
        my $y0 = $y1 - ( $valor / $max ) * $alto_util;

        $c->createRectangle( $x0, $y0, $x1, $y1, -fill => $color, -outline => '' );
        $c->createText( ( $x0 + $x1 ) / 2, $y0 - 8, -text => $valor );
        $c->createText( ( $x0 + $x1 ) / 2, $y1 + 14, -text => $nombre );
    }
}

# Barras horizontales, apiladas o simples, escala común $max.
# $filas = [ [ etiqueta, [ [valor, color], ... ], texto_final ], ... ]; $leyenda = [ [nombre, color], ... ] o undef.
sub dibujar_filas {
    my ( $c, $titulo, $filas, $max, $leyenda ) = @_;
    $c->delete('all');

    my $w = $c->width;
    my $h = $c->height;
    return if $w < 50 || $h < 50;

    my $fuente = [ 'Helvetica', 12, 'bold' ];
    $c->createText( $w / 2, 14, -text => $titulo, -font => $fuente );

    my $mt = 30;
    if ($leyenda) {
        my $x = 10;
        for my $l (@$leyenda) {
            $c->createRectangle( $x, 29, $x + 10, 39, -fill => $l->[1], -outline => '' );
            my $t = $c->createText( $x + 14, 34, -text => $l->[0], -anchor => 'w' );
            $x = ( $c->bbox($t) )[2] + 16;
        }
        $mt = 48;
    }

    unless (@$filas) {
        $c->createText( $w / 2, ( $mt + $h ) / 2, -text => 'Sin datos' );
        return;
    }

    my ( $ml, $mr ) = ( 90, 40 );
    my $ancho_util = $w - $ml - $mr;
    my $alto_fila  = ( $h - $mt - 6 ) / @$filas;
    $alto_fila = 28 if $alto_fila > 28;
    my $grosor = $alto_fila * 0.6;
    $grosor = 16 if $grosor > 16;

    $c->createLine( $ml, $mt, $ml, $mt + @$filas * $alto_fila, -fill => '#888' );
    for my $i ( 0 .. $#$filas ) {
        my ( $etiqueta, $segmentos, $final ) = @{ $filas->[$i] };
        my $yc = $mt + ( $i + 0.5 ) * $alto_fila;
        my $x  = $ml;
        $c->createText( $ml - 8, $yc, -text => $etiqueta, -anchor => 'e' );
        for my $s (@$segmentos) {
            next unless $s->[0];
            my $x1 = $x + $s->[0] / $max * $ancho_util;
            $c->createRectangle( $x, $yc - $grosor / 2, $x1, $yc + $grosor / 2,
                -fill => $s->[1], -outline => 'white' );
            $x = $x1;
        }
        $c->createText( $x + 6, $yc, -text => $final, -anchor => 'w' );
    }
}

# Pastel con leyenda a la derecha. $datos = [ [nombre, valor], ... ]
sub dibujar_pastel {
    my ( $c, $datos ) = @_;
    $c->delete('all');

    my $w = $c->width;
    my $h = $c->height;
    return if $w < 50 || $h < 50;

    $c->createText( $w / 2, 14, -text => 'Hallazgos por módulo',
        -font => [ 'Helvetica', 12, 'bold' ] );

    my $total = 0;
    $total += $_->[1] for @$datos;
    if ( !$total ) {
        $c->createText( $w / 2, $h / 2, -text => 'Sin hallazgos' );
        return;
    }

    my $ancho_leyenda = 140;
    my $d = ( $w - $ancho_leyenda < $h - 50 ? $w - $ancho_leyenda : $h - 50 ) - 20;
    return if $d < 20;
    my ( $x0, $y0 ) = ( 10, 30 + ( $h - 30 - $d ) / 2 );

    my $inicio = 90;
    my $ly     = $y0;
    for my $i ( 0 .. $#$datos ) {
        my ( $nombre, $valor ) = @{ $datos->[$i] };
        my $color  = $PALETA[ $i % @PALETA ];
        my $extent = 360 * $valor / $total;
        $extent = 359.99 if $extent > 359.99;    # 360 no dibuja nada
        $c->createArc( $x0, $y0, $x0 + $d, $y0 + $d,
            -start => $inicio, -extent => -$extent,
            -style => 'pieslice', -fill => $color, -outline => 'white' );
        $inicio -= $extent;

        my $lx = $x0 + $d + 20;
        $c->createRectangle( $lx, $ly, $lx + 12, $ly + 12, -fill => $color, -outline => '' );
        $c->createText( $lx + 18, $ly + 6, -text => "$nombre ($valor)", -anchor => 'w' );
        $ly += 20;
    }
}
