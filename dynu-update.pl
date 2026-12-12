#!/usr/bin/perl
use strict;
use warnings;
use LWP::UserAgent;
use URI::Escape qw(uri_escape);
use POSIX qw(strftime);

my $config_file = '/etc/dynu-update.conf';
my %config;

# 1. Parse Configuration File
open(my $cfg_fh, '<', $config_file) or die "Cannot open config file $config_file: $!\n";
while (my $line = <$cfg_fh>) {
    chomp $line;
    $line =~ s/^\s+|\s+$//g;
    next if $line eq '' || $line =~ /^#/;
    if ($line =~ /^([^=]+)=(.*)$/) {
        my ($key, $val) = ($1, $2);
        $key =~ s/^\s+|\s+$//g;
        $val =~ s/^\s+|\s+$//g;
        $config{$key} = $val;
    }
}
close($cfg_fh);

my $hostname_v6 = $config{'hostname_v6'} or die "Missing 'hostname_v6' in config\n";
my $hostname_v4 = $config{'hostname_v4'} or die "Missing 'hostname_v4' in config\n";
my $password    = $config{'password'}    or die "Missing 'password' in config\n";
my $interface   = $config{'interface'}   || 'enp7s0';
my $cache_file  = $config{'cache_file'}  || '/var/log/dynu_last_ip.txt';

sub log_msg {
    my ($msg) = @_;
    my $ts = strftime("%Y-%m-%d %H:%M:%S", localtime);
    print "[$ts] $msg\n";
}

# 2. Retrieve Current Public IPv4 Address (forcing IPv4 socket)
my $ua4 = LWP::UserAgent->new(
    timeout    => 10,
    local_addr => '0.0.0.0',
);

my $ipv4 = '';
for my $url ('https://api.ipify.org', 'https://checkip.amazonaws.com') {
    my $res = $ua4->get($url);
    if ($res->is_success) {
        $ipv4 = $res->decoded_content;
        $ipv4 =~ s/\s+//g;
        last if $ipv4 =~ /^\d{1,3}(\.\d{1,3}){3}$/;
        $ipv4 = '';
    }
}

# 3. Retrieve Permanent Global IPv6 Address (EUI-64, excluding temporary addresses)
my $ipv6 = '';
my @ip_out = `ip -6 addr show dev $interface scope global 2>/dev/null`;
for (my $i = 0; $i < scalar(@ip_out); $i++) {
    if ($ip_out[$i] =~ /inet6\s+([0-9a-fA-F:]+)\/\d+/) {
        my $candidate = $1;
        my $flags = $ip_out[$i] . ($ip_out[$i+1] // '');
        if ($flags !~ /temporary/) {
            $ipv6 = $candidate;
            last;
        }
    }
}

if (!$ipv4 && !$ipv6) {
    log_msg("Error: Could not retrieve either IPv4 or IPv6 address.");
    exit 1;
}

# 4. Load Previous Cached Values (format: ipv4|ipv6)
my ($prev_ipv4, $prev_ipv6) = ('', '');
if (-e $cache_file && open(my $in_fh, '<', $cache_file)) {
    my $line = <$in_fh> // '';
    chomp $line;
    ($prev_ipv4, $prev_ipv6) = split(/\|/, $line, 2);
    $prev_ipv4 //= '';
    $prev_ipv6 //= '';
    close($in_fh);
}

my $ua = LWP::UserAgent->new(timeout => 15);
my $updated_ipv4 = $prev_ipv4;
my $updated_ipv6 = $prev_ipv6;
my $had_error    = 0;

# 5. Update IPv6-only Hostname (hizbangA.freeddns.org) if IPv6 changed
if ($ipv6 && $ipv6 ne $prev_ipv6) {
    my $url_v6 = sprintf(
        "https://api.dynu.com/nic/update?hostname=%s&myip=no&myipv6=%s&password=%s",
        uri_escape($hostname_v6),
        uri_escape($ipv6),
        uri_escape($password)
    );
    my $res = $ua->get($url_v6);
    if ($res->is_success) {
        my $body = $res->decoded_content;
        $body =~ s/^\s+|\s+$//g;
        if ($body =~ /(good|nochg)/) {
            log_msg("Updated $hostname_v6 (IPv6-only) -> $ipv6 (Response: $body)");
            $updated_ipv6 = $ipv6;
        } else {
            log_msg("Dynu API rejected $hostname_v6 update! Response: $body");
            $had_error = 1;
        }
    } else {
        log_msg("HTTP Error updating $hostname_v6: " . $res->status_line);
        $had_error = 1;
    }
}

# 6. Update IPv4-only Hostname (hizbangB.freeddns.org) if IPv4 changed
if ($ipv4 && $ipv4 ne $prev_ipv4) {
    my $url_v4 = sprintf(
        "https://api.dynu.com/nic/update?hostname=%s&myip=%s&myipv6=no&password=%s",
        uri_escape($hostname_v4),
        uri_escape($ipv4),
        uri_escape($password)
    );
    my $res = $ua->get($url_v4);
    if ($res->is_success) {
        my $body = $res->decoded_content;
        $body =~ s/^\s+|\s+$//g;
        if ($body =~ /(good|nochg)/) {
            log_msg("Updated $hostname_v4 (IPv4-only) -> $ipv4 (Response: $body)");
            $updated_ipv4 = $ipv4;
        } else {
            log_msg("Dynu API rejected $hostname_v4 update! Response: $body");
            $had_error = 1;
        }
    } else {
        log_msg("HTTP Error updating $hostname_v4: " . $res->status_line);
        $had_error = 1;
    }
}

# 7. Save Updated Cache State
if ($updated_ipv4 ne $prev_ipv4 || $updated_ipv6 ne $prev_ipv6) {
    if (open(my $out_fh, '>', $cache_file)) {
        print $out_fh "$updated_ipv4|$updated_ipv6\n";
        close($out_fh);
    }
}

exit($had_error ? 1 : 0);
