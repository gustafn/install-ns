#!/bin/bash

do_clean=0
clean_only=0
build=0
while [ x"$1" != x ] ; do
    case $1 in
        clean) clean_only=1
            do_clean=1
            shift
            continue;;
        build) build=1
            shift
            continue;;
        *)  echo "argument '$1' ignored"
            shift
            continue;;
    esac
done

function version_greater_equal()
{
    printf '%s\n%s\n' "$2" "$1" | sort --check=quiet --version-sort
}

#
# if print_build_env == 1, write ENV variables (no just for OPENSSL) to
# ${ns_install_dir}/lib/install-ns.env
#

echo "------------------------ Settings ---------------------------------------"
# Installation directory and software versions to be installed.
start_dir=`pwd`
openssl_bin="${openssl_bin:-openssl}"

build_dir=${build_dir:-/usr/local/src}
#build_dir=/usr/local/src/oo2
ns_install_dir=${ns_install_dir:-/usr/local/ns}
#ns_install_dir=/usr/local/oo2

version_ns=${version_ns:-5.1.2}
#version_ns=GIT
git_branch_ns=${git_branch_ns:-main}
version_modules=${version_modules:-${version_ns}}
#version_modules=HEAD

#version_tcl=8.5.19
version_tcl=${version_tcl:-8.6.19}
version_tcllib=${version_tcllib:-1.20}
version_thread=${version_thread:-}
#version_thread=2.8.2
#version_thread=2.8.6
version_xotcl=${version_xotcl:-2.5.0}
#version_xotcl=HEAD
version_tdom=${version_tdom:-0.9.6}
#version_tdom=GIT
#version_tdom_git="master@{2014-11-01 00:00:00}"
version_openssl=${version_openssl:-SYSTEM}
version_nghttp3=${version_nghttp3:-1.15.0}
with_nghttp3=0
case "${version_openssl}" in
    [0-9]*)
        if version_greater_equal "${version_openssl}" 4.0.2; then
            with_nghttp3=1
        else
            version_nghttp3=
        fi
        ;;
    *)
        version_nghttp3=
        ;;
esac
ns_modules=${ns_modules:-}
ns_user=${ns_user:-nsadmin}
ns_group=${ns_group:-nsadmin}
with_mongo=${with_mongo:-0}
# Install the external libspf2 utility when nssmtpd is selected.
with_spfquery=${with_spfquery:-1}
case "$with_spfquery" in
    0|1) ;;
    *) echo "with_spfquery must be 0 or 1" >&2; exit 1 ;;
esac
# Optional native SPF evaluator for nssmtpd (Tcl interface needs NaviServer 5+).
with_spf2=${with_spf2:-0}
case "$with_spf2" in
    0|1) ;;
    *) echo "with_spf2 must be 0 or 1" >&2; exit 1 ;;
esac
with_ns_deprecated=${with_ns_deprecated:-1}
with_system_malloc=${with_system_malloc:-0}
with_ns_doc=${with_ns_doc:-1}
with_debug_flags=${with_debug_flags:-0}

#
# The setting "with_postgres=1" means that we want to install a fresh
# packaged PostgeSQL.
#
# The setting "with_postgres_driver=1" means that we want to install
# NaviServer with the nsdbpg driver (this requires that a at least a
# postgres client library is installed).
#
with_postgres=${with_postgres:-1}
with_postgres_driver=${with_postgres_driver:-1}

#
# the pg_* variables should be the path leading to the include and
# library file of postgres to be used in this build.  In particular,
# "libpq-fe.h" and "libpq.so" are typically needed.
pg_incl=${pg_incl:-/usr/include/postgresql}
pg_lib=${pg_lib:-/usr/lib}
pg_user=${pg_user:-postgres}
pg_packages=


if [ "${with_postgres_driver}" = "1" ] && [ "${ns_modules}" = "" ] ; then
    ns_modules=nsdbpg
fi

strip_word() {
  # $1 = list, $2 = word to remove
  out=
  for w in $1; do
    if [ "$w" = "$2" ]; then
      echo "filtered: $w from '$1'" >&2
    else
      out="${out:+$out }$w"
    fi  done
  printf '%s\n' "$out"
}

ns_version_major() {
  case "$1" in
    GIT|HEAD)
      # symbolic remote tip; caller may decide how to treat this
      echo ""
      return 0
      ;;
    ..)
      # local checkout: try to determine version from configure.ac
      if [ -f ../configure.ac ]; then
        sed -n 's/^[[:space:]]*AC_INIT([^,]*,[[:space:]]*\[\{0,1\}\([0-9][0-9]*\)\..*/\1/p' ../configure.ac | head -1
        return 0
      elif [ -f ../nsconfig.h.in ]; then
        sed -n 's/^#define[[:space:]]\+PACKAGE_VERSION[[:space:]]\+"\([0-9][0-9]*\)\..*/\1/p' ../nsconfig.h.in | head -1
        return 0
      fi
      echo ""
      return 0
      ;;
    *)
      case "$1" in
        [0-9]*)
          printf '%s\n' "$1" | cut -d. -f1
          ;;
        *)
          echo ""
          ;;
      esac
      ;;
  esac
}

ns_is_ge_5() {
  major="$(ns_version_major "$1")"
  [ -n "$major" ] && [ "$major" -ge 5 ]
}

case "$version_ns" in
  GIT|HEAD)
      # current remote development tip; known to be >= 5
      ns_modules="$(strip_word "$ns_modules" revproxy)"
    ;;
  *)
    if ns_is_ge_5 "$version_ns"; then
      ns_modules="$(strip_word "$ns_modules" revproxy)"
    fi
    ;;
esac


# ----------------------------------------------------------------------
#
# Check version info and derive more variables from it.
#
need_git=1
need_autoconf=1

# When getting Tcl via sourceforge tar ball
#   - the URL is https://downloads.sourceforge.net/sourceforge/tcl/tcl${version_tcl}-src.tar.gz
#   - the tarball is named tcl${version_tcl}-src.tar.gz
#   - the tcl_dir is named tcl${version_tcl}
#   - the thread library is included in the tar ball and placed in pkgs/thread
#
# When getting Tcl via tcl-lang.org
#   - the tcl_url is https://core.tcl-lang.org/tcl/tarball/tcl.tar.gz?uuid=${TCLTAG}
#   - the tcl_tarball is named tcl.tar.gz
#   - the tcl_dir is named tcl
#   - potential TCLTAG: trunk core-8-branch core-8-7-a5 core-8-6-branch core-8-6-12 core-8-5-19
#   - the thread library has to be obtained from
#     thread_url https://core.tcl-lang.org/thread/tarball/thread.tar.gz?uuid=${THREADTAG}
#   - the expanded tar file is named "thread"
#   - potential THREADTAG: trunk thread-2-8-branch thread-2-8-7 thread-2-7-3 thread-2-6-7
#
# When version name contains "." -> fetch from sourceforge
# else
#    - if name contains "branch" or trunk fetch always
#    - remove ${tcl_dir} before expanding tar
#
tcl_src_dir=tcl${version_tcl}

if [[ ${version_tcl} == *"."* ]] ; then
    echo "Tcl version number ${version_tcl} contains a DOT -> fetch Tcl from sourceforge"
    tcl_fetch_from_core=0
    tcl_fetch_always=0
    tcl_url=https://downloads.sourceforge.net/sourceforge/tcl/tcl${version_tcl}-src.tar.gz
    tcl_tar=tcl${version_tcl}-src.tar.gz
    tcl_src_dir=tcl${version_tcl}
else
    echo "${version_tcl} contains NO DOT -> fetch from Tcl core repos"
    tcl_fetch_from_core=1
    tcl_url=https://core.tcl-lang.org/tcl/tarball/tcl.tar.gz?uuid=${version_tcl}
    tcl_tar=tcl-${version_tcl}.tar.gz
    tcl_src_dir=tcl
    if [[ ${version_tcl} == *"branch"* ]] || [ "${version_tcl}" = "trunk" ] ; then
        tcl_fetch_always=1
    else
        tcl_fetch_always=0
    fi
fi

# comment for downloading from branch "core-9-0-b3-rc" (currently not supported)
#tcl_url=https://core.tcl-lang.org/tcl/tarball/core-9-0-b3-rc/tcl-core-9-0-b3-rc.tar.gz
#tcl_tar=tcl-core-9-0-b3-rc.tar.gz
#tcl_src_dir=tcl-core-9-0-b3-rc

# tags: https://core.tcl-lang.org/thread/taglist
if [ "${version_thread}" = "" ] && [ ${tcl_fetch_from_core} = "1" ] ; then
    case "${version_tcl}" in
        trunk|main)
            version_thread=main
            ;;
        core-9-*)
            # Tcl 9 tags and branches, including core-9-1-b1-rc.
            version_thread=main
            ;;
        9.*)
            # Numeric Tcl 9 release versions.
            version_thread=thread-3-0-0
            ;;
        core-8-5-*|8.5.*)
            version_thread=thread-2-6
            ;;
        *)
            version_thread=thread-2-8-10
            ;;
    esac
    thread_fetch_from_core=1
    case "${version_thread}" in
        main)
            thread_url="https://github.com/tcltk/thread/archive/refs/heads/${version_thread}.tar.gz"
            ;;
        *)
            thread_url="https://github.com/tcltk/thread/archive/refs/tags/${version_thread}.tar.gz"
            ;;
    esac
    #thread_url=https://core.tcl-lang.org/thread/tarball/thread.tar.gz?uuid=${version_thread}
    #thread_url=https://github.com/tcltk/thread/archive/refs/tags/${version_thread}.tar.gz

    thread_tar=thread-${version_thread}.tar.gz
    #thread_src_dir=thread
    thread_src_dir=thread-${version_thread}
else
    thread_fetch_from_core=0
    if [ ! "${version_thread}" = "" ] ; then
        thread_tar=thread${version_thread}.tar.gz
        #thread_url=https://downloads.sourceforge.net/sourceforge/tcl/thread${version_thread}.tar.gz
        thread_url=https://github.com/tcltk/thread/archive/refs/tags/${version_thread}.tar.gz
        thread_src_dir=thread-${version_thread}
    else
        thread_tar=""
        thread_url=""
        thread_src_dir=${tcl_src_dir}/pkgs/thread
    fi
fi

if [ ! "${version_tdom}" = "GIT" ] ; then
    if [ "${version_tdom}" = "0.9.0" ] || [ "${version_tdom}" = "0.9.1" ] ; then
        tdom_src_dir=tdom-${version_tdom}
        tdom_tar=tdom-${version_tdom}-src.tgz
        tdom_url=https://tdom.org/downloads/${tdom_tar}
    elif [[ ${version_tdom} == *"."* ]] ; then
        #
        # Download from the "downloads" directory.
        # Newer versions of tdom have "-src" as root directory.
        #
        tdom_src_dir=tdom-${version_tdom}-src
        tdom_tar=tdom-${version_tdom}-src.tgz
        tdom_url=https://tdom.org/downloads/${tdom_tar}
        # tdom.org/downloads/ does not work reliably inside github actions
        #tdom_url=https://openacs.org/downloads/${tdom_tar}
    else
        #
        # Download from tdom fossil
        #
        tdom_src_dir=tDOM-${version_tdom}
        tdom_tar=tDOM-${version_tdom}.tar.gz
        tdom_url=https://tdom.org/index.html/tarball/${version_tdom}/${tdom_tar}
    fi
else
    need_git=1
    tdom_src_dir=tdom
fi

if [ ! "${version_openssl}" = "SYSTEM" ]; then
    openssl_tar="openssl-${version_openssl}.tar.gz"
    openssl_src_dir="openssl-${version_openssl}"
    openssl_url="https://github.com/openssl/openssl/releases/download/openssl-${version_openssl}/${openssl_tar}"
    openssl_prefix="${openssl_prefix:-${ns_install_dir}/openssl-${version_openssl}}"
fi

if [ "${with_nghttp3}" = "1" ]; then
    nghttp3_tar="nghttp3-${version_nghttp3}.tar.gz"
    nghttp3_src_dir="nghttp3-${version_nghttp3}"
    nghttp3_url="https://github.com/ngtcp2/nghttp3/releases/download/v${version_nghttp3}/${nghttp3_tar}"
fi

tcllib_src_dir=tcllib-${version_tcllib}
tcllib_tar=${tcllib_src_dir}.tar.gz
tcllib_url=https://downloads.sourceforge.net/sourceforge/tcllib/${tcllib_tar}

if [ ! "${version_xotcl}" = "HEAD" ] ; then
    nsf_src_dir=nsf${version_xotcl}
    nsf_tar=${nsf_src_dir}.tar.gz
    nsf_url=https://downloads.sourceforge.net/sourceforge/next-scripting/${nsf_tar}
else
    nsf_src_dir=nsf
    need_git=1
fi

ns_tar=""
ns_url=""
if [ "${version_ns}" = "HEAD" ] || [ "${version_ns}" = "GIT" ] ; then
    need_git=1
    need_autoconf=1
    ns_src_dir=naviserver
elif [ "${version_ns}" = ".." ] ; then
    need_autoconf=1
    ns_src_dir=${start_dir}/..
else
    ns_tar=naviserver-${version_ns}.tar.gz
    ns_url=https://downloads.sourceforge.net/sourceforge/naviserver/${ns_tar}
    ns_src_dir=naviserver-${version_ns}
fi

if [ ! "${version_modules}" = "HEAD" ] && [ ! "${version_modules}" = "GIT" ] ; then
    modules_src_dir=modules
    modules_tar=naviserver-${version_modules}-modules.tar.gz
    modules_url=https://downloads.sourceforge.net/sourceforge/naviserver/${modules_tar}
else
    modules_src_dir=modules-git
    modules_tar=
    modules_url=
fi



export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8

echo "------------------------ Check System ----------------------------"
debian=0
redhat=0
macosx=0
sunos=0
freebsd=0
openbsd=0
archlinux=0
alpine=0
wolfi=0
opensuse=0

make="make"
type="type -p"
tar="tar"


uname=$(uname)
if [ "$uname" = "Darwin" ] ; then
    macosx=1
    group_listcmd="dscl . list /Groups | grep ${ns_group}"
    group_addcmd="dscl . create /Groups/${ns_group} PrimaryGroupID $((`dscl . -list /Groups PrimaryGroupID | awk '{print $2}' | sort -rn|head -1` + 1))"
    ns_user_addcmd="dscl . create /Users/${ns_user}; dseditgroup -o edit -a ${ns_user} -t user ${ns_group}"
    ns_user_addgroup_hint="dseditgroup -o edit -a YOUR_USERID -t user ${ns_group}"

    maxid=$(dscl . -list /Users UniqueID | awk '{print $2}' | sort -ug | tail -1)
    newid=$((maxid+1))

    osxversionmajor=$(sw_vers -productVersion | awk -F '.' '{print $1}')
    osxversionminor=$(sw_vers -productVersion | awk -F '.' '{print $2}')

    #
    # In OS X Yosemite (macOS 10.10.*) sysadminctl was added for creating users
    #
    if [ ${osxversionmajor} -gt 10 ] ; then
        ns_user_addcmd="sysadminctl -addUser ${ns_user} -UID ${newid}; dseditgroup -o edit -a ${ns_user} -t user ${ns_group}; dscl . -create /Users/${ns_user} PrimaryGroupID `dscl . -read  /Groups/nsadmin PrimaryGroupID | awk '{print $2}'`"
    elif [ ${osxversionminor} -ge 10 ] ; then
        ns_user_addcmd="sysadminctl -addUser ${ns_user} -UID ${newid}; dseditgroup -o edit -a ${ns_user} -t user ${ns_group}; dscl . -create /Users/${ns_user} PrimaryGroupID `dscl . -read  /Groups/nsadmin PrimaryGroupID | awk '{print $2}'`"
    else
        ns_user_addcmd="dscl . create /Users/${ns_user}; dscl . -create /Users/${ns_user} UniqueID ${newid}; dseditgroup -o edit -a ${ns_user} -t user ${ns_group}"
    fi

    ns_user_addgroup_hint="dseditgroup -o edit -a YOUR_USERID -t user ${ns_group}"

    #
    # Preconfigured for PostgreSQL 17 installed via MacPorts
    #
    pgversion=postgresql17

    if [ $with_postgres_driver = "1" ] ; then
        pg_incl=/opt/local/include/$pgversion/
        pg_lib=/opt/local/lib/$pgversion/
        pg_packages=$pgversion
    fi
    if [ $with_postgres = "1" ] ; then
        #
        # Also include the PostgreSQL "*-server" package
        #
        pg_packages="$pgversion $pgversion-server"
    fi

else
    #
    # Not Darwin
    #
    if [ -f "/etc/debian_version" ] ; then
        debian=1
        if [ $with_postgres = "1" ] ; then
            pg_packages="postgresql libpq-dev"
        elif [ $with_postgres_driver = "1" ] ; then
            pg_packages="libpq-dev"
        fi

    elif [ -f "/etc/redhat-release" ] ; then
        redhat=1
        if [ $with_postgres = "1" ] ; then
            pg_packages="postgresql postgresql-devel"
        elif [ $with_postgres_driver = "1" ] ; then
            pg_packages="postgresql-devel"
        fi

    elif [ -f "/etc/alpine-release" ] ; then
        alpine=1
        if [ "$with_postgres_driver" = "1" ] ; then
            pg_packages="libpq"
        fi
        if [ "$with_postgres" = "1" ] ; then
            pg_packages="postgresql ${pg_packages}"
        fi

    elif [ -r /etc/os-release ] && grep -Eq '^ID="?opensuse-(leap|tumbleweed)"?$' /etc/os-release ; then
        opensuse=1
        if [ "$with_postgres_driver" = "1" ] ; then
            pg_packages="postgresql-devel"
            pg_incl="/usr/include/pgsql"
        fi
        if [ "$with_postgres" = "1" ] ; then
            pg_packages="postgresql postgresql-server postgresql-devel"
        fi

    elif [ -f "/etc/os-release" ] && grep -q '^ID="?wolfi"?$' /etc/os-release 2>/dev/null ; then
        wolfi=1
        if [ $with_postgres_driver = "1" ] ; then
            pg_packages="libpq"
        fi
        if [ $with_postgres = "1" ] ; then
            pg_packages="postgresql ${pg_packages}"
        fi

    elif [ -f "/etc/arch-release" ] ; then
        archlinux=1
        if [ $with_postgres = "1" ] || [ $with_postgres_driver = "1" ] ; then
            pg_packages="postgresql"
        fi

    elif [ "$uname" = 'SunOS' ] ; then
        sunos=1
        make="gmake"
        export CC="gcc -m64"
        if [ $with_postgres = "1" ] ; then
            pg_packages="postgresql-960"
            pg_incl=/opt/pgsql960/include
            pg_lib=/opt/pgsql960/lib
        fi

    elif [ "$uname" = "FreeBSD" ] ; then
        freebsd=1
        make="gmake"
        type="type"
        # adjust CC compiler
        export CC=clang
        export PATH="/usr/local/bin:/usr/local/sbin:${PATH}"
        pgserver=$(pkg search -q postgresql | awk '{print $1}' | grep -E '^postgresql[0-9]+-server' | sort -V | tail -1)
        pgclient=$(pkg search -q postgresql | awk '{print $1}' | grep -E '^postgresql[0-9]+-client' | sort -V | tail -1)
        pgserver_base=$(printf '%s\n' "$pgserver" | sed -E 's/-[0-9].*$//')
        pgclient_base=$(printf '%s\n' "$pgclient" | sed -E 's/-[0-9].*$//')
        echo "---> FreeBSD pg package selection: pgserver $pgserver_base pgclient $pgclient_base"
        if [ $with_postgres = "1" ] ; then
            pg_packages="$pgserver_base $pgclient_base"
        elif [ $with_postgres_driver = "1" ] ; then
            pg_packages="$pgclient_base"
        fi
        if [ $with_postgres = "1" ] || [ $with_postgres_driver = "1" ] ; then
            pg_incl=/usr/local/include
            pg_lib=/usr/local/lib
        fi
        # make sure that bash is installed here, such that the recommendation for bash works below
        pkg install -y bash

    elif [ "$uname" = "OpenBSD" ] ; then
        make="gmake"
        openbsd=1
        export CC=clang
        if [ $with_postgres = "1" ] ; then
            pg_packages="postgresql-client postgresql-server"
        elif [ $with_postgres_driver = "1" ] ; then
            pg_packages="postgresql-client"
        fi
        if [ $with_postgres = "1" ] || [ $with_postgres_driver = "1" ] ; then
            pg_incl=/usr/local/include/postgresql
            pg_lib=/usr/local/lib
        fi
    fi

    group_addcmd="groupadd ${ns_group}"

    if [ "$freebsd" = "1" ] ; then
        group_addcmd="pw groupadd ${ns_group}"
        ns_user_addcmd="pw useradd ${ns_user} -g ${ns_group}"
    elif [ "$openbsd" = "1" ] ; then
        ns_user_addcmd="useradd -m -g ${ns_group} ${ns_user}"
    else
        ns_user_addcmd="useradd -g ${ns_group} ${ns_user}"
    fi

    group_listcmd="grep ${ns_group} /etc/group"
    ns_user_addgroup_hint="sudo usermod -a -G ${ns_group} YOUR_USERID"
fi
echo "---> OS settings for $uname: debian=${debian} redhat=${redhat} macosx=${macosx} sunos=${sunos} freebsd=${freebsd} openbsd=${openbsd} archlinux=${archlinux} alpine=${alpine} wolfi=${wolfi}"


echo "
Installation Script for NaviServer

This script automates the installation of Tcl, NaviServer, essential
NaviServer modules, tcllib, libthread, XOTcl, and tDOM from
scratch. It downloads the source code from their official releases and
compiles each component.

The script has a long heritage:
(c) 2008      Malte Sussdorff, Nima Mazloumi
(c) 2012-2026 Gustaf Neumann

Tested under macOS, Ubuntu 12.04, 13.04, 14.04, 16.04, 18.04, 20.04, 24.04,
Debian bookworm, trixie, Raspbian 9.4, OmniOS r151014, OpenBSD 6.1, 6.3, 6.6,
6.8, 6.9, 7.8, FreeBSD 12.2, 13.0, 14.0, 15.0, Fedora Core 18, 20, 32, 35, CentOS
7, Roxy Linux 8.4, 9.6, ArchLinux, Alpine 3.18, 3.19

LICENSE    This program comes with ABSOLUTELY NO WARRANTY;
           This is free software, and you are welcome to redistribute it under certain conditions;
           For details see http://www.gnu.org/licenses.

SETTINGS   build_dir              (Build directory)                 ${build_dir}
           ns_install_dir         (Installation directory)          ${ns_install_dir}
           version_ns             (Version of NaviServer)           ${version_ns}
           git_branch_ns          (Branch for git checkout of ns)   ${git_branch_ns}
           version_modules        (Version of NaviServer Modules)   ${version_modules}
           version_tcllib         (Version of Tcllib)               ${version_tcllib}
           version_thread         (Version Tcl thread library)      ${version_thread}
           version_xotcl          (Version of NSF/NX/XOTcl)         ${version_xotcl}
           version_tcl            (Version of Tcl)                  ${version_tcl}
           version_tdom           (Version of tDOM)                 ${version_tdom}
           version_openssl        (Version of OpenSSL)              ${version_openssl}
           version_nghttp3        (Version of nghttp3)              ${version_nghttp3}
           ns_user                (NaviServer user)                 ${ns_user}
           ns_group               (NaviServer group)                ${ns_group}
                                  (Make command)                    ${make}
                                  (Type command)                    ${type}
           ns_modules             (Modules, e.g. nsdblmdb)          ${ns_modules}
           with_spfquery          (nssmtpd SPF runtime utility)     ${with_spfquery}
           with_spf2              (nssmtpd libspf2 support)         ${with_spf2}
           with_mongo             (Add MongoDB client and server)   ${with_mongo}
           with_postgres          (Install PostgreSQL DB server)    ${with_postgres}
           with_postgres_driver   (Add PostgreSQL driver support)   ${with_postgres_driver}
           with_ns_deprecated     (NaviServer with deprecated cmds) ${with_ns_deprecated}
           with_system_malloc     (Tcl compiled with system malloc) ${with_system_malloc}
           with_debug_flags       (Tcl and nsd compiled with debug) ${with_debug_flags}
           with_ns_doc            (NaviServer documentation)        ${with_ns_doc}"

if [ $with_postgres = "1" ] ; then
    echo "
           pg_user                (PostgreSQL user)                 ${pg_user}
                                  (PostgreSQL include)              ${pg_incl}
                                  (PostgreSQL lib)                  ${pg_lib}
                                  (PostgreSQL Packages)             ${pg_packages}
"
fi


if [ $build = "0" ] && [ ! $clean_only = "1" ] ; then
    echo "
WARNING    Check Settings AND Cleanup section before running this script!
           If you know what you're doing then call the call the script as

              sudo bash $0 build
"
    exit
fi

echo "------------------------ Cleanup -----------------------------------------"

# The cleanup on the installation dir is optional, since it might
# delete something else not from our installation.
#rm -rf ${ns_install_dir}

mkdir -p ${build_dir}
cd ${build_dir}

if [ "$do_clean" = "1" ] ; then
    rm -r ${tcl_src_dir}
    rm -r ${tcllib_src_dir}
    rm -rf naviserver-${version_ns}
    rm -rf modules modules-git
    rm -r ${thread_src_dir}
    rm -rf ${nsf_src_dir}
    rm -rf ${tdom_src_dir} tdom
fi

# just clean?
if [ "$clean_only" = "1" ] ; then
  exit
fi

echo "------------------------ Save config variables in ${ns_install_dir}/lib/nsConfig.sh"
mkdir -p  ${ns_install_dir}/lib
cat << EOF > ${ns_install_dir}/lib/nsConfig.sh
#
# This file was automatically created and is used for install-oacs.sh
# to pick up the configuration settings from install-ns.sh.
#
#        DO NOT EDIT
#
build_dir="${build_dir}"
ns_install_dir="${ns_install_dir}"
version_ns=${version_ns}
version_modules=${version_modules}
version_tcl=${version_tcl}
version_tcllib=${version_tcllib}
version_thread=${version_thread}
version_xotcl=${version_xotcl}
version_tdom=${version_tdom}
ns_user=${ns_user}
pg_user=${pg_user}
ns_group=${ns_group}
with_mongo=${with_mongo}
with_spfquery=${with_spfquery}
SPFQUERY="${SPFQUERY:-}"
with_spf2=${with_spf2}
SPF2_CFLAGS="${SPF2_CFLAGS:-}"
SPF2_LIBS="${SPF2_LIBS:--lspf2}"
with_postgres=${with_postgres}
with_postgres_driver=${with_postgres_driver}
with_ns_deprecated=${with_ns_deprecated}
with_system_malloc=${with_system_malloc}
pg_incl="${pg_incl}"
pg_lib="${pg_lib}"
make="${make}"
type="${type}"
debian=${debian}
redhat=${redhat}
macosx=${macosx}
sunos=${sunos}
freebsd=${freebsd}
archlinux=${archlinux}
alpine=${alpine}
wolfi=${wolfi}
opensuse=${opensuse}
EOF

echo "------------------------ Check User and Group --------------------"

group=$(eval ${group_listcmd})
echo "${group_listcmd} => $group"
if [ "x$group" = "x" ] ; then
    echo "creating group ${ns_group} with command ${group_addcmd}"
    eval ${group_addcmd}
fi

id=$(id -u ${ns_user})
if [ $? != "0" ] ; then
    if [ "$debian" = "1" ] \
           || [ "$macosx" = "1" ] \
           || [ "$archlinux" = "1" ] \
           || [ "$freebsd" = "1" ] \
           || [ "$openbsd" = "1" ] \
           || [ "$opensuse" = "1" ]
    then
        echo "creating user ${ns_user} with command ${ns_user_addcmd}"
        eval "${ns_user_addcmd}"
    else
        echo "User ${ns_user} does not exist; you might add it with a command like"
        echo "     sudo ${ns_user_addcmd}"
        exit 1
    fi
fi

echo "------------------------ System dependencies ---------------------------------"
set -o errexit

mongodb=
if [ "$with_mongo" = "1" ] ; then
    need_git=1
    debian10=0
    # Avoid Ubuntu, which has /etc/lsb-release
    if [ "$debian" = "1" ] && [ ! -f /etc/lsb-release ] ; then
        debian_version=`cat /etc/debian_version`
        if version_greater_equal $debian_version 10 ; then
            debian10=1
        fi
    fi
    if [ "$debian10" = "1" ] ; then
        PKG_OK=$(dpkg-query -W --showformat='${Status}\n' mongodb-org|grep "install ok installed")
        if [ "" = "$PKG_OK" ] ; then
            sudo apt-get install -y gnupg
            curl -s -L https://www.mongodb.org/static/pgp/server-5.0.asc | sudo apt-key add -
            echo "deb http://repo.mongodb.org/apt/debian buster/mongodb-org/5.0 main" | sudo tee /etc/apt/sources.list.d/mongodb-org-5.0.list
            sudo apt-get update
            sudo apt-get install -y mongodb-org
        fi
        mongodb="libtool autoconf cmake"
    elif [ "$debian" = "1" ] ; then
        mongodb="libtool autoconf cmake mongodb"

    elif [ "$opensuse" = "1" ] ; then
        echo "Warning: automatic MongoDB installation is not implemented for openSUSE."
    fi
fi

if [ "${need_git}" = "1" ] ; then
    git=git
else
    git=
fi

if [ "${need_autoconf}" = "1" ] ; then
    autoconf=autoconf
else
    autoconf=
fi
with_openssl_configure_flag=

# BEGIN external SPF utility support
install_spfquery() {
    spfquery_executable=
    [ "$with_spfquery" = 1 ] || return 0
    spfquery_selected=0
    for spfquery_module in $ns_modules; do
        if [ "$spfquery_module" = nssmtpd ]; then spfquery_selected=1; break; fi
    done
    [ "$spfquery_selected" = 1 ] || return 0
    if [ -n "${SPFQUERY:-}" ]; then
        case "$SPFQUERY" in
            /*) spfquery_executable=$SPFQUERY ;;
            *) echo "WARNING: SPFQUERY must be an absolute path; skipping SPF utility" >&2; return 0 ;;
        esac
    else
        spfquery_package=
        if [ "$debian" = 1 ]; then
            spfquery_package=spfquery
            spfquery_executable=/usr/bin/spfquery.libspf2
            apt-get install -y "$spfquery_package" || true
        elif [ "$alpine" = 1 ]; then
            spfquery_package=libspf2-tools
            spfquery_executable=/usr/bin/spfquery
            apk add --no-cache "$spfquery_package" || true
        elif [ "$redhat" = 1 ]; then
            spfquery_package=libspf2-progs
            spfquery_executable=/usr/bin/spfquery.libspf2
            if command -v dnf >/dev/null 2>&1; then
                dnf install -y "$spfquery_package" || true
            else
                yum install -y "$spfquery_package" || true
            fi
        elif [ "$opensuse" = 1 ]; then
            spfquery_package=libspf2-tools
            spfquery_executable=/usr/bin/spf_query
            zypper --non-interactive install "$spfquery_package" || true
        else
            echo "WARNING: automatic spfquery installation is unavailable on this platform; set SPFQUERY to a preinstalled libspf2 utility" >&2
            return 0
        fi
    fi
    if [ ! -f "$spfquery_executable" ] || [ ! -x "$spfquery_executable" ]; then
        echo "WARNING: libspf2 utility unavailable at $spfquery_executable; skipping SPF link" >&2
        spfquery_executable=
    fi
}

link_spfquery() {
    [ -n "$spfquery_executable" ] || return 0
    spfquery_link="$ns_install_dir/bin/spfquery"
    if [ -L "$spfquery_link" ] && [ "$(readlink "$spfquery_link")" = "$spfquery_executable" ]; then
        return 0
    fi
    # Preserve administrator-managed files and links, including broken links.
    if [ -e "$spfquery_link" ] || [ -L "$spfquery_link" ]; then
        echo "WARNING: preserving existing $spfquery_link; expected target $spfquery_executable" >&2
        return 0
    fi
    if ln -s "$spfquery_executable" "$spfquery_link"; then
        echo "SPF utility: $spfquery_link -> $spfquery_executable"
    else
        echo "WARNING: could not create $spfquery_link; SPF utility remains optional" >&2
    fi
}
# END external SPF utility support

install_spfquery

# Install both packages explicitly so removing development packages from a
# container does not autoremove the runtime library.
if [ "$with_spf2" = "1" ]; then
    case " $ns_modules " in
        *" nssmtpd "*) ;;
        *) echo "with_spf2=1 requires nssmtpd in ns_modules" >&2; exit 1 ;;
    esac
    if [ "$debian" = "1" ]; then
        if apt-cache show libspf2-2t64 >/dev/null 2>&1; then
            spf2_runtime=libspf2-2t64
        else
            spf2_runtime=libspf2-2
        fi
        apt-get install -y libspf2-dev "$spf2_runtime"
    elif [ "$alpine" = "1" ]; then
        apk add --no-cache libspf2-dev libspf2
    elif [ -n "${SPF2_CFLAGS:-}${SPF2_LIBS:-}" ]; then
        echo "Using preinstalled libspf2 via SPF2_CFLAGS/SPF2_LIBS"
    else
        echo "Automatic libspf2 installation supports Debian/Ubuntu and Alpine. Install it manually and set SPF2_CFLAGS/SPF2_LIBS on this platform." >&2
        exit 1
    fi
fi

openssl_packages=

if [ "${version_openssl}" = "SYSTEM" ]; then
    openssl_packages=openssl
fi

if [ "$debian" = "1" ] ; then
    # On Debian/Ubuntu, make sure we have zlib installed, otherwise
    # NaviServer can't provide compression support
    #
    # In CI/container environments, avoid interactive debconf prompts
    # (e.g. tzdata via locales or dependencies).
    #
    if [ -n "${CI:-}" ] || [ -f /.dockerenv ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
        export DEBIAN_FRONTEND=noninteractive
        export TZ="${TZ:-Etc/UTC}"
    fi
    apt-get install -y make ${autoconf} pkg-config locales gcc zlib1g-dev \
            curl zip unzip ${openssl_packages} ${openssl_packages:+libssl-dev} \
            ${pg_packages} ${git} ${mongodb} || exit 1
    locale-gen en_US.UTF-8
    update-locale LANG="en_US.UTF-8"

elif [ "$redhat" = "1" ] ; then
    # packages for FC/RHL

    if [ -x "/usr/bin/dnf" ] ; then
        pkgmanager=/usr/bin/dnf
    else
        pkgmanager=yum
    fi

    ${pkgmanager} install make ${autoconf} automake gcc zlib zlib-devel \
                  curl zip unzip ${openssl_packages} ${openssl_packages:+openssl-devel} \
                  ${pg_packages} ${git} ${mongodb}
    export LANG=en_US.UTF-8
    localedef --verbose --force -i en_US -f UTF-8 en_US.UTF-8

elif [ "$opensuse" = "1" ] ; then
    #
    # Packages for openSUSE Leap and Tumbleweed.
    #
    zypper --non-interactive refresh
    zypper --non-interactive install \
        make ${autoconf} automake gcc \
        pkg-config patch zlib zlib-devel \
        curl zip unzip \
        ${openssl_packages} ${openssl_packages:+libopenssl-devel} \
        glibc-locale glibc-i18ndata glibc-gconv-modules-extra \
        ${pg_packages} ${git} ${mongodb}

    localedef_status=0
    localedef --force -i en_US -f UTF-8 en_US.UTF-8 || localedef_status=$?
    case "$localedef_status" in
        0|1) ;;
        *)
            echo "Failed to generate en_US.UTF-8 (status $localedef_status)" >&2
            exit "$localedef_status"
            ;;
    esac
    if [ "$(LC_ALL=en_US.UTF-8 locale charmap)" != "UTF-8" ]; then
        echo "Generated en_US.UTF-8 locale is not usable" >&2
        exit 1
    fi
    export LANG=en_US.UTF-8

elif [ "$archlinux" = "1" ] ; then
    pacman -Sy --noconfirm gcc make ${pg_packages}

elif [ "$alpine" = "1" ] ; then
    apk add musl-dev zlib ${openssl_packages} ${pg_packages}
    dev_packages="curl musl-dev gcc make zlib-dev ${openssl_packages:+openssl-dev} autoconf automake patch"
    if [ $with_postgres_driver = "1" ] ; then
        dev_packages="${dev_packages} libpq-dev"
    fi
    apk add $dev_packages

elif [ "$wolfi" = "1" ] ; then
    apk add zlib ${openssl_packages} ${pg_packages}
    dev_packages="curl clang make zlib-dev ${openssl_packages:+openssl-dev} autoconf automake patch"
    if [ $with_postgres_driver = "1" ] ; then
        dev_packages="${dev_packages} postgresql-dev"
    fi
    apk add $dev_packages


elif [ "$macosx" = "1" ] ; then
    port install ${autoconf} automake zlib curl zip unzip ${openssl_packages} \
         ${pg_packages} ${git} ${mongodb}
    if [ "${version_openssl}" = "SYSTEM" ]; then
        with_openssl_configure_flag="--with-openssl=/opt/local"
    fi

elif [ "$sunos" = "1" ] ; then
    # packages for OpenSolaris/OmniOS
    pkg install pkg://omnios/developer/versioning/git \
        ${autoconf} automake /developer/gcc51 zlib \
        curl compress/zip compress/unzip \
        ${pg_packages} ${git} ${mongodb}
    pkg install \
        developer/object-file \
        developer/linker \
        developer/library/lint \
        developer/build/gnu-make \
        system/header \
        system/library/math/header-math \
        archiver/gnu-tar

    #ln -s /opt/gcc-4.8.1/bin/gcc /bin/gcc
    tar="gtar"

elif [ "$freebsd" = "1" ] ; then
    pkg_list="gmake llvm ${openssl_packages} autoconf-switch automake curl zip unzip gtar ${pg_packages} ${autoconf} ${git} ${mongodb}"
    echo "FreeBSD package list: ${pkg_list}"
    pkg install -y ${pkg_list}
    tar="gtar"

elif [ "$openbsd" = "1" ] ; then
    export AUTOCONF_VERSION=2.69
    export AUTOMAKE_VERSION=1.15

    pkg_add curl zip unzip-- bash gmake gtar-- ${git} ${mongodb} ${pg_packages}
    pkg_add automake-1.15.1p1 autoconf-2.69p3

    command -v autoconf
    command -v automake
    command -v aclocal
    tar="gtar"

    if [ "${version_openssl}" = "SYSTEM" ]; then
        openssl_pkg=$(pkg_info -Q openssl | grep -E '^openssl-3\.' | sort -V | tail -1)
        if [ -n "$openssl_pkg" ]; then
            pkg_add "$openssl_pkg"
        else
            echo "Could not resolve OpenBSD OpenSSL 3.x package"
            exit 1
        fi
        echo "---> OpenBSD selected version of the openssl package: <$openssl_pkg>"

        openssl_base=$(printf '%s\n' "$openssl_pkg" | sed -E 's/^openssl-([0-9]+)\.([0-9]+).*/eopenssl\1\2/')

        openssl_bin="/usr/local/bin/${openssl_base}"
        with_openssl_configure_flag="--with-openssl=/usr/local/include/${openssl_base},/usr/local/lib/${openssl_base}"
    fi
fi

# nsdblmdb is built from the nsdbbdb source with the LMDB backend.
with_lmdb=0
for module in ${ns_modules}; do
    if [ "$module" = "nsdblmdb" ]; then
        with_lmdb=1
        break
    fi
done

lmdb_include=
lmdb_lib=
if [ "$with_lmdb" = "1" ]; then
    # Keep runtime packages installed when container builds remove headers.
    if [ "$debian" = "1" ]; then
        apt-get install -y liblmdb-dev liblmdb0 || exit 1
    elif [ "$redhat" = "1" ]; then
        ${pkgmanager} install -y lmdb-devel || exit 1
    elif [ "$opensuse" = "1" ]; then
        zypper --non-interactive install lmdb-devel || exit 1
    elif [ "$archlinux" = "1" ]; then
        pacman -Sy --noconfirm git lmdb || exit 1
    elif [ "$alpine" = "1" ]; then
        apk add git lmdb lmdb-dev || exit 1
        dev_packages="${dev_packages} lmdb-dev"
    elif [ "$wolfi" = "1" ]; then
        apk add git lmdb-dev || exit 1
    elif [ "$macosx" = "1" ]; then
        port install lmdb || exit 1
        lmdb_include=/opt/local/include
        lmdb_lib=/opt/local/lib
    elif [ "$freebsd" = "1" ]; then
        pkg install -y lmdb || exit 1
        lmdb_include=/usr/local/include
        lmdb_lib=/usr/local/lib
    elif [ "$openbsd" = "1" ]; then
        pkg_add lmdb || exit 1
        lmdb_include=/usr/local/include
        lmdb_lib=/usr/local/lib
    else
        echo "Using system LMDB headers and library for nsdblmdb."
    fi
fi

echo "------------------------ Downloading sources ----------------------------"

# Function to set a value in the pseudo-associative array
chksum_set_value() {
    local key=$(echo $1 | sed -r 's/[-.]/_/g')
    local value="$2"
    #echo setting "arr_${key}='$value'"
    eval "arr_${key}='$value'"
}

# Function to get a value from the pseudo-associative array
chksum_get_value() {
    local key=$(echo $1 | sed -r 's/[-.]/_/g')
    eval "echo \$arr_${key}"
}

#
# Set known checksum values.
#
# Do not save checksums for changing branches, such as:
#
#chksum_set_value tcl-core-8-6-14-rc.tar.gz 4a8834f8b7ec68087e21a05779758956d559c88491cc43020d445ff3edaabaab

chksum_set_value tcl8.6.13-src.tar.gz      43a1fae7412f61ff11de2cfd05d28cfc3a73762f354a417c62370a54e2caf066
chksum_set_value tcl8.6.14-src.tar.gz      5880225babf7954c58d4fb0f5cf6279104ce1cd6aa9b71e9a6322540e1c4de66
chksum_set_value tcl8.6.15-src.tar.gz      861e159753f2e2fbd6ec1484103715b0be56be3357522b858d3cbb5f893ffef1
chksum_set_value tcl8.6.16-src.tar.gz      91cb8fa61771c63c262efb553059b7c7ad6757afa5857af6265e4b0bdc2a14a5
chksum_set_value tcl8.6.17-src.tar.gz      a3903371efcce8a405c5c245d029e9f6850258a60fa3761c4d58995610949b31
chksum_set_value tcl8.6.18-src.tar.gz      14f9af32b1767ff718477a8f974ad03c34341097e6b43f4ce54644ee974e268e
chksum_set_value tcl9.0.0-src.tar.gz       3bfda6dbaee8e9b1eeacc1511b4e18a07a91dff82d9954cdb9c729d8bca4bbb7
chksum_set_value tcl9.0.1-src.tar.gz       a72b1607d7a399c75148c80fcdead88ed3371a29884181f200f2200cdee33bbc
chksum_set_value tcl9.0.2-src.tar.gz       e074c6a8d9ba2cddf914ba97b6677a552d7a52a3ca102924389a05ccb249b520
chksum_set_value tcl9.0.3-src.tar.gz       2537ba0c86112c8c953f7c09d33f134dd45c0fb3a71f2d7f7691fd301d2c33a6
chksum_set_value tcl9.0.5-src.tar.gz       30976086a2aa577dca715736085d089ba32b4171f4fdac1798e115cf1b4e678d
chksum_set_value tcl9.1b0-src.tar.gz       7a5cba88694512b12bd052e5ddc1c80a1eeed5247d57a7735306137fc7533d1d
chksum_set_value tcl9.1.0-src.tar.gz       536c45543f64d6eb11832d97ba3494aacff046fbc5040273bd55258d0e448ff1

chksum_set_value tcl-core-8-5-19.tar.gz    45bf6624144d063e12dcc840a27d9edfedf9a4d33c8362f95f718a2ea7e799a1
chksum_set_value tcl-core-8-6-14.tar.gz    4a8834f8b7ec68087e21a05779758956d559c88491cc43020d445ff3edaabaab
chksum_set_value tcl-core-8-6-13.tar.gz    69d4b1192a3ad94c1748e1802c5cf727b2dbba400f5560407f9af19f3d8fd6b3
chksum_set_value tcl-core-8-6-15.tar.gz    40a6432db8bd9e5725582d758352c15f7dcacfc33c58f10599cdc3f709f4c2bd
chksum_set_value tcl-core-8-6-16.tar.gz    a142d2c6f6ca979c5747e9fd6c8220d7b0a783412b46e9bda0ee7baafedba258
chksum_set_value tcl-core-8-6-17.tar.gz    7acf617a70eb558b76f01514e24a7472a1659ead39aa9444eeb2cd6f054c0d86
chksum_set_value tcl-core-8-6-18.tar.gz    eb8319ad93ffda0fd4c8ac0413ceec002fcaaa6e5004b69359aecf964ae93695
chksum_set_value tcl-core-8-6-19.tar.gz    dc8fc8a305244bc07002a6d8e723be1b63b69ab35447bade7e85f6c6b9ff75ea
chksum_set_value tcl-core-8-7-a5.tar.gz    7dd250dc6a76af47f3fc96b218906cfd166edf63c5d142186d632b500a6030eb

chksum_set_value tcllib-1.20.tar.gz        e3b097475bcb93c4439df4a088daa59592e1937beee2a2c8495f4f0303125d71
chksum_set_value tcllib-2.0.tar.gz         590263de0832ac801255501d003441a85fb180b8ba96265d50c4a9f92fde2534

chksum_set_value thread-thread-2-8-10.tar.gz e8cdae2484877644d37a6134105a416006e7b8e373112461f94a87e198d2f278

chksum_set_value tdom-0.9.1-src.tgz        3b1f644cf07533fe4afaa8cb709cb00a899d9e9ebfa66f4674aa2dcfb398242c
chksum_set_value tdom-0.9.3-src.tgz        b46bcb6750283bcf41bd6f220cf06e7074752dc8b9a87a192bd81e53caad53f9
chksum_set_value tdom-0.9.4-src.tgz        f947d38cbb7978ec1510e3cf894a672a4ad18cb823b8c9bb3604934ebe4c4546
chksum_set_value tdom-0.9.5-src.tgz        ce22e3f42da9f89718688bf413b82fbf079b40252ba4dd7f2a0e752232bb67e8
chksum_set_value tdom-0.9.6-src.tgz        6d24734aef46d1dc16f3476685414794d6a4e65f48079e1029374477104e8319

chksum_set_value nsf2.3.0.tar.gz           3940c4c00e18900abac8d57c195498f563c3cdb65157257af57060185cfd7ba9
chksum_set_value nsf2.4.0.tar.gz           51bd956d8db19f9bc014bec0909f73659431ce83f835c479739b5384d3bcc1f6
chksum_set_value nsf2.5.0.tar.gz           a5c5f5fdd3e4c1d10e2bf4dc67a6ff2feadbdf7b973d5f82a2c42703251cb04d

#chksum_set_value thread-thread-2-8-branch.tar.gz 1674cd723f175afc55912694b01d1918539eefc3d2e8fef0b8b509f7ae77d490
chksum_set_value thread-thread-2-8-branch.tar.gz 21d69cfb8a010957398ee6fd41a03a770941803971ae0b5d17229684cec6ce88

chksum_set_value naviserver-5.0.3.tar.gz          e29ca00d6c5d3c19e38ba63305ab89d71253405f11807cdb43c4b7fa3a9db3e1
chksum_set_value naviserver-5.0.4.tar.gz          9a407b5d43e371dae897ea67f3cd1a3a0c3bd16ef61451b562645b75b1a55f07
chksum_set_value naviserver-5.0.4-modules.tar.gz  1e718c2425b1b955fcef3746b9c41372b89baed6dac5d84414852a443587afa7
chksum_set_value naviserver-5.0.5-modules.tar.gz  29a8d5b167baf0ff3ba53a624180967e9d498854b72dc3bdaff9d319adc7d194

chksum_set_value openssl-4.0.2.tar.gz 736b467530f916737b7031310ccb21d8218c6229e61e8e160cd1d3458cd543a8
chksum_set_value openssl-4.0.3.tar.gz 325b5c806167c13b40b1ffeadfe0248197c00eccc4cf123ec1e28d2d2fd216d9

chksum_set_value nghttp3-1.15.0.tar.gz 0e431c81eb2d3df5ced048d6e942925ff922ad053e76a0274eea7b164c9b776e


# Get and print a value
# echo "The value of key1 is: $(chksum_get_value "tdom-0.9.1-src.tgz")"

function fail {
  echo $1 >&2
  exit 1
}

function retry {
  local n=1
  local max=5
  local delay=15
  local rc

  while true; do
    "$@"
    rc=$?

    if [ $rc -eq 0 ]; then
      return 0
    fi

    if [ $n -ge $max ]; then
      echo "The command has failed after $n attempts, error code: $rc."
      return $rc
    fi

    echo "Command failed. Attempt $n/$max, error code: $rc"
    n=$((n + 1))
    sleep $delay
  done
}

function file_sha256() {
    local filename="$1"

    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "${filename}" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "${filename}" | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "${filename}" | sed 's/.* //'
    else
        return 1
    fi
}

function file_checksum_ok() {
    local filename="$1"
    local expected actual

    expected=$(chksum_get_value "${filename}")

    #
    # An existing, nonempty file without a known checksum is accepted.
    #
    if [ -z "${expected}" ]; then
        [ -s "${filename}" ]
        return
    fi

    actual=$(file_sha256 "${filename}") || {
        echo "Cannot calculate SHA-256 checksum for ${filename}" >&2
        return 1
    }

    if [ "${actual}" != "${expected}" ]; then
        echo "Checksum mismatch for ${filename}" >&2
        echo "    Expected: ${expected}" >&2
        echo "    Actual:   ${actual}" >&2
        return 1
    fi

    return 0
}

function download_file() {
    local target_filename="$1"
    local download_url="$2"
    local provided_checksum
    local actual_checksum
    local max_attempts=5
    local attempt=1
    local extraflags

    provided_checksum=$(chksum_get_value "${target_filename}")

    #
    # Reuse a cached file only when it is nonempty and, when a checksum
    # is available, its checksum is correct.
    #
    if [ -f "${target_filename}" ]; then
        if file_checksum_ok "${target_filename}"; then
            echo "No need to fetch ${target_filename} (already available and valid)"
            return 0
        fi

        echo "Removing invalid cached file ${target_filename}"
        rm -f "${target_filename}"
    fi

    while [ "${attempt}" -le "${max_attempts}" ]; do
        echo "Downloading (${attempt}) ${target_filename} from ${download_url} ..."

        if [ "${attempt}" = "$((max_attempts - 1))" ]; then
            extraflags="--http1.1"
        elif [ "${attempt}" = "${max_attempts}" ]; then
            extraflags="--max-time 300 --connect-timeout 300 --keepalive-time 300 -v --trace-time"
        else
            extraflags=""
        fi

        rm -f "${target_filename}"

        if retry curl ${extraflags} -f -L -s -k -S \
                --retry 5 --retry-delay 2 --retry-connrefused \
                -H "Connection: close" \
                -o "${target_filename}" "${download_url}"
        then
            if [ -n "${provided_checksum}" ]; then
                if file_checksum_ok "${target_filename}"; then
                    echo "... checksum of ${target_filename} OK"
                    return 0
                fi
            elif [ -s "${target_filename}" ]; then
                actual_checksum=$(file_sha256 "${target_filename}" || true)

                echo "No checksum provided for ${target_filename}."
                if [ -n "${actual_checksum}" ]; then
                    echo "Consider adding:"
                    echo "chksum_set_value ${target_filename} ${actual_checksum}"
                fi
                return 0
            fi
        fi

        rm -f "${target_filename}"
        attempt=$((attempt + 1))
    done

    echo "Failed to download a valid ${target_filename} after ${max_attempts} attempts." >&2
    return 1
}

if [ "${tcl_fetch_always}" = "1" ] ; then
    rm -f ${tcl_tar}
fi

if [ ! -f ${tcl_tar} ] ; then
    #https://github.com/tcltk/tcl/archive/refs/tags/core-8-6-12.tar.gz
    #echo "Downloading ${tcl_tar} from ${tcl_url} ..."
    #curl -L -s -k -o ${tcl_tar} ${tcl_url}
    #curl --max-time 300 --connect-timeout 300 --keepalive-time 300 -v --trace-time \
    #     -L -s -k -o ${tcl_tar} ${tcl_url}
    download_file $tcl_tar $tcl_url
else
    echo "No need to fetch ${tcl_tar} (already available)"
fi

if [ ! "${thread_tar}" = "" ] ; then
    download_file ${thread_tar} ${thread_url}
fi


if [ ! -f ${tcllib_tar} ] ; then
    download_file ${tcllib_tar} ${tcllib_url}
fi

case "${version_openssl}" in
    SYSTEM|"")
        # Keep the current OS/package OpenSSL handling.
        ;;
    [0-9]*)
        download_file "$openssl_tar" "$openssl_url"
        ;;
    *)
        echo "Unsupported OpenSSL version: ${version_openssl}" >&2
        exit 1
        ;;
esac

if [ "${with_nghttp3}" = "1" ]; then
    download_file "${nghttp3_tar}" "${nghttp3_url}"
fi


# All versions of tcllib up to 1.15 were named tcllib-*.
# tcllib-1.16 was named a while Tcllib-1.16 (capital T), but has been renamed later
# to the standard naming conventions. tcllib-1.17 is fine again.
#if [ ! -f ${tcllib_tar} ] ; then
#    curl -L -s -k -o ${tcllib_tar} https://downloads.sourceforge.net/sourceforge/tcllib/Tcllib-${version_tcllib}.tar.bz2
#    tcllib_src_dir=Tcllib
#fi

if [ ! "${version_ns}" = ".." ] ; then
    if [ ! "${ns_tar}" = "" ] ; then
        download_file ${ns_tar} ${ns_url}
    else
        if [ ! -d naviserver ] ; then
            git clone https://github.com/naviserver-project/naviserver.git
        else
            cd ${build_dir}/naviserver
            git pull
        fi
        if [ ! "${git_branch_ns}" = "" ] ; then
            cd ${build_dir}/naviserver
            git checkout ${git_branch_ns}
        fi
    fi
fi

cd ${build_dir}
if [ ! "${modules_tar}" = "" ] ; then
    download_file ${modules_tar} ${modules_url}
    ${tar} zxf naviserver-${version_modules}-modules.tar.gz
else
    if [ ! -d ${modules_src_dir} ] ; then
        mkdir ${modules_src_dir}
    fi

    modules='
        letsencrypt
        nsaccess
        nsaspell
        nsauthpam
        nschartdir
        nsclamav
        nscoap
        nsconf
        nsdbbdb
        nsdbi
        nsdbilite
        nsdbimy
        nsdbipg
        nsdbmysql
        nsdbpg
        nsdbsqlite
        nsdbtds
        nsdhcpd
        nsdns
        nsexample
        nsexpat
        nsfortune
        nsgdchart
        nsicmp
        nsimap
        nsldap
        nsldapd
        nsloopctl
        nsmemcache
        nsocaml
        nsoracle
        nsphp
        nsradiusd
        nsrtsp
        nssavi
        nsshell
        nssip
        nssmtpd
        nssnmp
        nsstats
        nssys
        nssyslogd
        nstftpd
        nstk
        nsudp
        nsvfs
        nswebpush
        nszlib
        revproxy
        websocket
    '
    cd ${modules_src_dir}
    for module in ${ns_modules}
    do
        [ "$module" = "nsdblmdb" ] && continue
        if [ ! -d $module ] ; then
            git clone https://github.com/naviserver-project/$module
        else
            cd $module
            git pull
            cd ..
        fi
    done
fi

cd ${build_dir}

# Use a separate checkout for the LMDB build to keep its objects separate
# from the Berkeley DB build, including when using a release module bundle.
if [ "$with_lmdb" = "1" ]; then
    lmdb_src="${modules_src_dir}/nsdblmdb"
    if [ -d "$lmdb_src" ]; then
        git -C "$lmdb_src" pull --ff-only || exit 1
    else
        git clone https://github.com/naviserver-project/nsdbbdb "$lmdb_src" || exit 1
    fi
fi

if [ ! "${version_xotcl}" = "HEAD" ] ; then
    download_file ${nsf_tar} ${nsf_url}
else
    if [ ! -d nsf ] ; then
        #git clone https://github.com/nm-wu/nsf.git
        git clone https://github.com/gustafn/nsf.git
    else
        cd nsf
        git pull
        cd ${build_dir}
    fi
fi

if [ $with_mongo = "1" ] ; then
    if [ ! -d mongo-c-driver ] ; then
        git clone https://github.com/mongodb/mongo-c-driver
    else
        cd mongo-c-driver
        git pull
        cd ${build_dir}
    fi
fi

if [ ! "${version_tdom}" = "GIT" ] ; then
    download_file $tdom_tar $tdom_url
    ${tar} zxf ${tdom_tar}
else
    if [ ! -f "tdom/${version_tdom_git}" ] ; then
        #
        # Get the newest version of tDOM from git
        #
        rm -rf tdom
        echo "get  tDOM via: git clone https://github.com/tDOM/tdom.git"
        git clone https://github.com/tDOM/tdom.git
        # cd tdom
        # git checkout 'master@{2012-12-31 00:00:00}'
        # cd ${build_dir}
    fi
fi


#exit
echo "------------------------ Installing Tcl ---------------------------------"

cd ${build_dir}
rm -rf ${tcl_src_dir}
${tar} xfz ${tcl_tar}

set +o errexit
cd ${build_dir}/${tcl_src_dir}
TCL9=$(grep 'define.*TCL_MAJOR_VERSION.*9' generic/tcl.h)
if [ "${TCL9}" = "" ] ; then
    enable_threads="--enable-threads"
else
    enable_threads=""
fi

set -o errexit

if [ $with_system_malloc = "1" ] ; then
    echo "patching Tcl with SYSTEM malloc patch ..."
    if [ "${TCL9}" = "" ] ; then
        #
        # Tcl 8.*
        #
        patch_file=tcl86-system-malloc.patch
        cat <<EOF > $patch_file
Index: generic/tclThreadAlloc.c
==================================================================
--- generic/tclThreadAlloc.c
+++ generic/tclThreadAlloc.c
@@ -305,11 +305,19 @@
  * Side effects:
  *	May allocate more blocks for a bucket.
  *
  *----------------------------------------------------------------------
  */
-
+#define SYSTEM_MALLOC 1
+#if defined(SYSTEM_MALLOC)
+char *
+TclpAlloc(
+    unsigned int numBytes)     /* Number of bytes to allocate. */
+{
+    return (char*) malloc(numBytes);
+}
+#else
 char *
 TclpAlloc(
     unsigned int reqSize)
 {
     Cache *cachePtr;
@@ -366,10 +374,11 @@
     if (blockPtr == NULL) {
        return NULL;
     }
     return Block2Ptr(blockPtr, bucket, reqSize);
 }
+#endif
 
 /*
  *----------------------------------------------------------------------
  *
  * TclpFree --
@@ -382,11 +391,19 @@
  * Side effects:
  *	May move blocks to shared cache.
  *
  *----------------------------------------------------------------------
  */
-
+#if defined(SYSTEM_MALLOC)
+void
+TclpFree(
+    char *ptr)         /* Pointer to memory to free. */
+{
+    free(ptr);
+    return;
+}
+#else
 void
 TclpFree(
     char *ptr)
 {
     Cache *cachePtr;
@@ -425,10 +442,11 @@
     if (cachePtr != sharedPtr &&
            cachePtr->buckets[bucket].numFree > bucketInfo[bucket].maxBlocks) {
        PutBlocks(cachePtr, bucket, bucketInfo[bucket].numMove);
     }
 }
+#endif
 
 /*
  *----------------------------------------------------------------------
  *
  * TclpRealloc --
@@ -441,11 +459,19 @@
  * Side effects:
  *	Previous memory, if any, may be freed.
  *
  *----------------------------------------------------------------------
  */
-
+#if defined(SYSTEM_MALLOC)
+char *
+TclpRealloc(
+    char *oldPtr,              /* Pointer to alloced block. */
+    unsigned int numBytes)     /* New size of memory. */
+{
+    return realloc(oldPtr, numBytes);
+}
+#else
 char *
 TclpRealloc(
     char *ptr,
     unsigned int reqSize)
 {
@@ -519,10 +545,11 @@
        memcpy(newPtr, ptr, reqSize);
        TclpFree(ptr);
     }
     return newPtr;
 }
+#endif
 
 /*
  *----------------------------------------------------------------------
  *
  * TclThreadAllocObj --


EOF
        patch -p0 --fuzz=3 < $patch_file
    else
        #
        # Tcl 9.*
        #
        patch_file=tcl9-system-malloc.patch
        cat <<EOF > $patch_file
--- generic/tclThreadAlloc.c-orig	2024-09-23 01:12:41.711892003 +0000
+++ generic/tclThreadAlloc.c	2024-09-23 01:12:41.711892003 +0000
@@ -297,7 +297,15 @@
  *
  *----------------------------------------------------------------------
  */
-
+#define SYSTEM_MALLOC 1
+#if defined(SYSTEM_MALLOC)
+void *
+TclpAlloc(
+    size_t numBytes)     /* Number of bytes to allocate. */
+{
+    return malloc(numBytes);
+}
+#else
 void *
 TclpAlloc(
     size_t reqSize)
@@ -345,6 +353,7 @@
     }
     return Block2Ptr(blockPtr, bucket, reqSize);
 }
+#endif
 
 /*
  *----------------------------------------------------------------------
@@ -361,7 +370,15 @@
  *
  *----------------------------------------------------------------------
  */
-
+#if defined(SYSTEM_MALLOC)
+void
+TclpFree(
+    void *ptr)         /* Pointer to memory to free. */
+{
+    free(ptr);
+    return;
+}
+#else
 void
 TclpFree(
     void *ptr)
@@ -404,6 +421,7 @@
        PutBlocks(cachePtr, bucket, bucketInfo[bucket].numMove);
     }
 }
+#endif
 
 /*
  *----------------------------------------------------------------------
@@ -420,7 +438,15 @@
  *
  *----------------------------------------------------------------------
  */
-
+#if defined(SYSTEM_MALLOC)
+void *
+TclpRealloc(
+    void *oldPtr,              /* Pointer to alloced block. */
+    size_t numBytes)     /* New size of memory. */
+{
+    return realloc(oldPtr, numBytes);
+}
+#else
 void *
 TclpRealloc(
     void *ptr,
@@ -485,6 +511,7 @@
     }
     return newPtr;
 }
+#endif
 
 /*
  *----------------------------------------------------------------------
EOF
        patch -p0 < $patch_file
    fi
    echo "patching Tcl with SYSTEM malloc patch $patch_file DONE"
fi

cd ${build_dir}
rm -rf ${tcl_src_dir}/pkgs/sqlit* ${tcl_src_dir}/pkgs/itcl* ${tcl_src_dir}/pkgs/tdbc*

cd ${build_dir}/${tcl_src_dir}/unix
echo PWD=`pwd`
echo Running: ./configure ${enable_threads} --prefix=${ns_install_dir}
./configure ${enable_threads} --prefix=${ns_install_dir}
#./configure ${enable_threads} --prefix=${ns_install_dir} --with-naviserver=${ns_install_dir}

if [ -n "${NS_INSTALL_DEBUG_ENV:-}" ]; then
  echo "------------------------ Debug Environment ------------------------"
  echo "PWD=$PWD"
  echo "PATH=$PATH"
  echo "CC=${CC}"
  echo "CXX=${CXX}"
  echo "MAKEFLAGS=${MAKEFLAGS}"
  echo "CCACHE_DIR=${CCACHE_DIR}"
  echo "CCACHE_MAXSIZE=${CCACHE_MAXSIZE}"
  echo "whoami=$(whoami 2>/dev/null || true)"
  echo "id=$(id 2>/dev/null || true)"
  command -v "${CC:-cc}" 2>/dev/null || true
  type "${CC:-cc}" 2>/dev/null || true
  echo "---------------------------------------------------------------"
fi

if [ "${with_debug_flags}" = "1" ] ; then
    sed -i.bak -e 's/-DNDEBUG=1//' -e 's/-DNDEBUG//' Makefile
    extra_debug_flags="CFLAGS_OPTIMIZE=-O0 -g"
else
    extra_debug_flags="EXTRA_DEBUG_FLAGS="
fi

tcl_makeflags="${tcl_makeflags:--j4}"

echo "Compiling Tcl with extra flags: ${tcl_makeflags} ${extra_debug_flags}"

case "${version_tcl}:$(uname -s)" in
    9.0.4:Linux)
        tcl_build_libpath="$(pwd)${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"

        env LD_LIBRARY_PATH="${tcl_build_libpath}" \
            ${make} ${tcl_makeflags} "${extra_debug_flags}"

        env LD_LIBRARY_PATH="${tcl_build_libpath}" \
            ${make} install
        ;;
    *)
        ${make} ${tcl_makeflags} "${extra_debug_flags}"
        ${make} install
        ;;
esac

if [ -n "${NS_INSTALL_DEBUG_CCACHE:-}" ]; then
  if command -v ccache >/dev/null 2>&1; then
    echo "------------------------ Debug ccache ----------------------------"
    ccache -p || true
    echo "---------------------------------------------------------------"
  fi
fi

# Make sure, we have a tclsh in ns/bin
if [ -f ${ns_install_dir}/bin/tclsh ] ; then
    rm ${ns_install_dir}/bin/tclsh
fi
source ${ns_install_dir}/lib/tclConfig.sh
ln -sf ${ns_install_dir}/bin/tclsh${TCL_VERSION} ${ns_install_dir}/bin/tclsh

#
# Go back where you started from
#
cd ${build_dir}


echo "------------------------ Installing Tcllib ------------------------------"

${tar} xf ${tcllib_tar}
#export TCL_PKG_PREFER_LATEST=1
cd ${tcllib_src_dir}
sed -i.bak '/package require Tcl 8.2/d' installer.tcl
./configure --prefix=${ns_install_dir}
${make} install
cd ..


if [ ! "${version_openssl}" = "SYSTEM" ]; then
    echo "------------------------ Installing OpenSSL ${version_openssl} ----------------"

    cd "${build_dir}"
    rm -rf "${openssl_src_dir}"
    ${tar} xfz "${openssl_tar}"
    cd "${openssl_src_dir}"

    ./Configure \
        --prefix="${openssl_prefix}" \
        --openssldir="${openssl_prefix}/ssl" \
        --libdir=lib \
        shared \
        "-Wl,-rpath,${openssl_prefix}/lib"

    ${make} -j4
    ${make} install_sw
    ${make} install_ssldirs

    if [ ! -r "${openssl_prefix}/ssl/openssl.cnf" ]; then
        echo "OpenSSL configuration file was not installed:" \
             "${openssl_prefix}/ssl/openssl.cnf" >&2
        exit 1
    fi

    #
    # override the with_openssl_configure_flag if it was provided
    #
    openssl_bin="${openssl_prefix}/bin/openssl"
    openssl_libdir="${openssl_prefix}/lib"
    export OPENSSL="${openssl_bin}"
    export LDFLAGS="${LDFLAGS:+${LDFLAGS} }-L${openssl_libdir} -Wl,-rpath,${openssl_libdir}"
    export PKG_CONFIG_PATH="${openssl_libdir}/pkgconfig${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"
    with_openssl_configure_flag="--with-openssl=${openssl_prefix}/include,${openssl_libdir}"

    cd "${build_dir}"
fi

if [ "${with_nghttp3}" = "1" ]; then
    echo "------------------------ Installing nghttp3 ${version_nghttp3} ----------------"

    cd "${build_dir}"
    rm -rf "${nghttp3_src_dir}"
    ${tar} xfz "${nghttp3_tar}"
    cd "${nghttp3_src_dir}"

    ./configure \
        --prefix="${ns_install_dir}" \
        --libdir="${ns_install_dir}/lib" \
        --enable-lib-only

    ${make} -j4
    ${make} install

    export PKG_CONFIG_PATH="${ns_install_dir}/lib/pkgconfig${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"

    cd "${build_dir}"
fi

echo "------------------------ Installing NaviServer ---------------------------"

cd ${build_dir}

ns_configure_args="--with-tcl=${ns_install_dir}/lib --prefix=${ns_install_dir} ${with_openssl_configure_flag}"
echo "---> final configure args: $ns_configure_args"

if [ ! "${ns_tar}" = "" ] ; then
    ${tar} zxvf ${ns_tar}
    cd ${ns_src_dir}
    ./configure ${ns_configure_args}
else
    cd ${ns_src_dir}
    if [ ! -f configure ] ; then
        echo PWD=`pwd` PATH=${PATH}
        ls -1ltr
        echo version_ns=${version_ns} start_dir=${start_dir} ns_src_dir=${ns_src_dir}
        bash autogen.sh ${ns_configure_args}
    else
        ./configure ${ns_configure_args}
    fi
fi

#
# We have no extra section in general for these flags, so we use sed
# to update the structures available cross versions. This is fragile.
#
if [ "${with_debug_flags}" = "1" ] ; then
    sed -i.bak -e 's/-DNDEBUG=1//' -e 's/-DNDEBUG//' include/Makefile.global
    extra_debug_flags="CFLAGS_OPTIMIZE=-O0 -g"
else
    extra_debug_flags="EXTRA_DEBUG_FLAGS="
fi

if  [ "${with_ns_deprecated}" = "0" ] ; then
    sed -i.bak -e 's/-std=c99/-DNS_NO_DEPRECATED -std=c99/' include/Makefile.global
fi

${make} clean

echo "Compiling NaviServer with extra flags: ${extra_debug_flags}"
${make} -j4 all "${extra_debug_flags}"

if [ "${version_ns}" = "HEAD" ] || [ "${version_ns}" = "GIT" ] || [ "${version_ns}" = ".." ] ; then
    if [ ! "${with_ns_doc}" = "0" ] ; then
        ${make} "DTPLITE=${ns_install_dir}/bin/tclsh $ns_install_dir/bin/dtplite" build-doc
    fi
fi

export OPENSSL="${openssl_bin}"
${make} install
cd ${build_dir}

link_spfquery

for module in ${ns_modules}
do
    echo "------------------------ Installing modules/${module} ----------------------"
    cd "${modules_src_dir}/${module}" || exit 1

    if [ "${module}" = "nsdblmdb" ]; then
        ${make} NAVISERVER="${ns_install_dir}" LMDB=1 \
            DBINCLUDE="${LMDB_INCLUDE:-$lmdb_include}" DBLIB="${LMDB_LIB:-$lmdb_lib}" \
            "${extra_debug_flags}" all install || exit 1
    elif [ "${module}" = "nssmtpd" ]; then
        if [ "$with_spf2" = "1" ] && ! grep -q 'WITH_SPF2' Makefile; then
            echo "This nssmtpd source does not support WITH_SPF2; select a newer module version." >&2
            exit 1
        fi
        # Avoid retaining an object compiled with a different feature setting.
        ${make} NAVISERVER="${ns_install_dir}" clean
        ${make} NAVISERVER="${ns_install_dir}" WITH_SPF2="$with_spf2" \
            SPF2_CFLAGS="${SPF2_CFLAGS:-}" SPF2_LIBS="${SPF2_LIBS:--lspf2}" \
            "${extra_debug_flags}" all install
    elif [ "${module}" = "nsdbpg" ] || [ "${module}" = "nsdbipg" ] ; then
        ${make} PGLIB="${pg_lib}" PGINCLUDE="${pg_incl}" NAVISERVER="${ns_install_dir}" "${extra_debug_flags}" all install
    else
        ${make} NAVISERVER=${ns_install_dir} "${extra_debug_flags}" all install
    fi
    cd ${build_dir}
done


if [ "${thread_tar}" = "" ] ; then
    # Use the thread library as distributed with Tcl
    echo "------------------------ Compile and install libthread from Tcl Sources ------------------"
    cd ${build_dir}/${tcl_src_dir}/pkgs/thread*
    ./configure ${enable_threads} --prefix=${ns_install_dir} --with-tcl=${ns_install_dir}/lib \
                --with-naviserver=${ns_install_dir}
    ${make} clean
    ${make} install
    cd ${build_dir}

else
    echo "------------------------ Compile and install libthread from ${thread_tar} ----------------"

    rm -rf ${thread_src_dir}
    ${tar} xvfz ${thread_tar}

    # GitHub archives may lack Fossil source-version metadata.
    if [ ! -s "${thread_src_dir}/manifest.uuid" ]; then
        printf '%s\n' unknown > "${thread_src_dir}/manifest.uuid"
    fi

    if [ ! -f ${thread_src_dir}/tclconfig ] ; then
        #url=https://core.tcl-lang.org/tclconfig/tarball/tclconfig.tar.gz?uuid=tcl8-compat
        url=https://github.com/tcltk/tclconfig/archive/refs/heads/tcl8-compat.tar.gz
        download_file tclconfig.tar.gz $url
        ${tar} xvf tclconfig.tar.gz
        #ln -s ${build_dir}/tclconfig ${thread_src_dir}/tclconfig
        echo "ln -s ${build_dir}/tclconfig-tcl8-compat ${thread_src_dir}/tclconfig"
        ln -s ${build_dir}/tclconfig-tcl8-compat ${thread_src_dir}/tclconfig
    else
        echo "No need to fetch tclconfig (already available)"
    fi

    cd ${thread_src_dir}/unix/
    ../configure ${enable_threads} --prefix=${ns_install_dir} --exec-prefix=${ns_install_dir} \
                 --with-tcl=${ns_install_dir}/lib \
                 --with-naviserver=${ns_install_dir}
    make
    ${make} install
    #
    # Copy installed naviserver flavor of libthread to a special name.
    # Use for the time being "cp" instead of "mv" to keep old
    # configuration (not expeclsting the suffix) files working.
    #
    # thread2.8.6/libthread2.8.6.so -> thread2.8.6/libthread-ns2.8.6.so
    #binary=${ns_install_dir}/lib/thread${version_thread}/libthread${version_thread}.so
    #if [ -f "$binary" ] ; then
    #    cp $binary ${ns_install_dir}/lib/thread${version_thread}/libthread-ns${version_thread}.so
    #else
    #    binary=${ns_install_dir}/lib/thread${version_thread}/libthread${version_thread}.dylib
    #    cp $binary ${ns_install_dir}/lib/thread${version_thread}/libthread-ns${version_thread}.dylib
    #fi
    cd ${build_dir}
fi

if [ $with_mongo = "1" ] ; then
    echo "------------------------ MongoDB-driver ----------------------------------"

    cd mongo-c-driver
    cmake .
    ${make}
    ${make} install
    if [ $debian = "1" ] ; then
        ldconfig -v
    fi
    if [ $redhat = "1" ] ; then
        ldconfig -v
    fi
    cd ${build_dir}
fi

echo "------------------------ Installing XOTcl 2.* (with_mongo $with_mongo) -----------------"

if [ ! "${version_xotcl}" = "HEAD" ] ; then
    ${tar} xfz ${nsf_tar}
fi
cd ${nsf_src_dir}

#export CC=gcc

if [ $with_mongo = "1" ] ; then
    echo "------------------------ WITH MONGO"

    ./configure ${enable_threads} --enable-symbols \
                --prefix=${ns_install_dir} --exec-prefix=${ns_install_dir} --with-tcl=${ns_install_dir}/lib \
                --with-nsf=../../ \
                --with-mongoc=/usr/local/include/libmongoc-1.0/,/usr/local/lib/ \
                --with-bson=/usr/local/include/libbson-1.0,/usr/local/lib/
else
    ./configure ${enable_threads} --enable-symbols \
                --prefix=${ns_install_dir} --exec-prefix=${ns_install_dir} --with-tcl=${ns_install_dir}/lib
fi

if [ "$with_debug_flags" = "1" ] ; then
    sed -i.bak -e 's/-DNDEBUG=1//' -e 's/-DNDEBUG//' Makefile
    ${make} CFLAGS_OPTIMIZE=-g
else
    ${make}
fi
${make} install
cd ..

echo "------------------------ Installing tDOM --------------------------------"

if [ "${version_tdom}" = "GIT" ] ; then
    cd tdom
    if [ ! -f "${version_tdom_git}" ] ; then
        git checkout "${version_tdom_git}"
        echo > "${version_tdom_git}"
    fi
    cd unix
else
    #${tar} xfz tDOM-${version_tdom}.tgz
    cd ${tdom_src_dir}/unix
fi
../configure ${enable_threads} --disable-tdomalloc --prefix=${ns_install_dir} --exec-prefix=${ns_install_dir} --with-tcl=${ns_install_dir}/lib
${make} install
cd ../..

echo "------------------------ Set permissions --------------------------------"

# set up minimal permissions in ${ns_install_dir}
chgrp -R ${ns_group} ${ns_install_dir}
chmod -R g+w ${ns_install_dir}

echo "

Congratulations, you have installed NaviServer.

You can now run plain NaviServer by typing the following command:

  sudo ${ns_install_dir}/bin/nsd -f -u ${ns_user} -g ${ns_group} -t ${ns_install_dir}/conf/nsd-config.tcl

As a next step, you need to configure the server according to your needs,
or you might want to use the server with OpenACS (search for /install-oacs.sh).
Consult as a reference the alternate configuration files in ${ns_install_dir}/conf/

"
#################################################################
if [ "$alpine" = "1" ] || [ "$wolfi" = "1" ] ; then
    echo "You might consider to cleanup develoment packages:"
    echo "        apk del git $dev_packages"
fi

if [ "${print_build_env:-0}" = "1" ]; then
    cat > "${ns_install_dir}/lib/install-ns.env" <<EOF
OPENSSL=${openssl_bin}
CHOWN=${chown_bin:-chown}
EOF
fi
