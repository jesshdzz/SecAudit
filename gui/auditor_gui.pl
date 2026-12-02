#!/usr/bin/perl
# gui/auditor_gui.pl — Prototipo (semana 1, rol C).
#
# Valida las tres cosas que pide el plan:
#   1. Abrir una ventana mínima con Perl-Tk.
#   2. Dibujar una barra en Tk::Canvas (gráfica de barras por severidad).
#   3. Ejecutar un comando y leer su salida (./auditor.sh -l, sin root).
#
# Uso:  perl gui/auditor_gui.pl
use strict;
use warnings;
use utf8;
use FindBin qw($RealBin);
use Tk;
use Tk::ROText;

my $ROOT    = "$RealBin/..";
my $AUDITOR = "$ROOT/auditor.sh";

# Datos de prueba (después saldrán del results.tsv).
my @SEVERIDADES = (
    [ 'CRITICA', 4,  '#c0392b' ],
    [ 'ALTA',    8,  '#e67e22' ],
    [ 'MEDIA',   11, '#f1c40f' ],
    [ 'BAJA',    3,  '#3498db' ],
);

my $mw = MainWindow->new( -title => 'SecAudit — prototipo' );
$mw->geometry('760x520');

# --- Arriba: botón y área de salida del comando ---------------------------
my $top = $mw->Frame->pack( -side => 'top', -fill => 'x', -padx => 8, -pady => 6 );
my $btn = $top->Button(
    -text    => 'Listar módulos (auditor.sh -l)',
    -command => sub { listar_modulos() },
)->pack( -side => 'left' );
my $status = $top->Label( -text => 'Listo', -anchor => 'w' )
    ->pack( -side => 'left', -padx => 10 );

my $out = $mw->Scrolled(
    'ROText',
    -scrollbars => 'oe',
    -height     => 8,
    -wrap       => 'none',
)->pack( -side => 'top', -fill => 'x', -padx => 8 );

# --- Abajo: canvas con la gráfica de barras -------------------------------
my $canvas = $mw->Canvas(
    -width              => 720,
    -height             => 300,
    -background         => 'white',
    -highlightthickness => 1,
)->pack( -side => 'top', -fill => 'both', -expand => 1, -padx => 8, -pady => 8 );

dibujar_barras( $canvas, \@SEVERIDADES );

# Redibuja si cambia el tamaño de la ventana.
$canvas->Tk::bind( '<Configure>' => sub { dibujar_barras( $canvas, \@SEVERIDADES ) } );

MainLoop;

# ---------------------------------------------------------------------------

# Ejecuta auditor.sh -l y muestra su salida línea por línea sin congelar la GUI.
sub listar_modulos {
    $out->delete( '1.0', 'end' );
    unless ( -x $AUDITOR ) {
        $status->configure( -text => "No se encontró $AUDITOR" );
        return;
    }

    my $pid = open( my $fh, '-|', $AUDITOR, '-l' );
    unless ( defined $pid ) {
        $status->configure( -text => "No se pudo ejecutar: $!" );
        return;
    }
    binmode( $fh, ':encoding(UTF-8)' );

    $btn->configure( -state => 'disabled' );
    $status->configure( -text => 'Ejecutando...' );

    $mw->fileevent(
        $fh,
        'readable',
        sub {
            my $linea = <$fh>;
            if ( defined $linea ) {
                $linea =~ s/\t/  |  /g;    # solo para mostrarlo
                $out->insert( 'end', $linea );
                $out->see('end');
            }
            else {
                $mw->fileevent( $fh, 'readable', '' );
                close($fh);
                my $rc = $? >> 8;
                $status->configure( -text => $rc == 0 ? 'Listo' : "Terminó con código $rc" );
                $btn->configure( -state => 'normal' );
            }
        }
    );
}

# Dibuja una gráfica de barras vertical. $datos = [ [nombre, valor, color], ... ]
sub dibujar_barras {
    my ( $c, $datos ) = @_;
    $c->delete('all');

    my $w = $c->width;
    my $h = $c->height;
    return if $w < 50 || $h < 50;

    my ( $ml, $mr, $mt, $mb ) = ( 40, 20, 30, 40 );
    my $ancho_util = $w - $ml - $mr;
    my $alto_util  = $h - $mt - $mb;

    my $max = 1;
    for my $d (@$datos) { $max = $d->[1] if $d->[1] > $max }

    $c->createText( $w / 2, 14, -text => 'Hallazgos por severidad',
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