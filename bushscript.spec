Name:           bushscript
Version:        1.20
Release:        1%{?dist}
Summary:        BushScript - a lightweight scripting language

License:        MIT
URL:            https://github.com/Arsromnov/BushScript
Source0:        %{name}-%{version}.tar.gz

BuildArch:      noarch

%description
simple programming lang written on QuickJS



%prep
%setup -q

%build

%install
install -d -m 0755 %{buildroot}%{_bindir}
install -m 0755 bsh %{buildroot}%{_bindir}/bsh

install -d -m 0755 %{buildroot}%{_datadir}/bushscript/std
install -m 0644 src/std/*.js %{buildroot}%{_datadir}/bushscript/std/

install -d -m 0755 %{buildroot}%{_docdir}/%{name}
install -m 0644 docs/*.md %{buildroot}%{_docdir}/%{name}/
install -m 0644 docs/modules/*.md %{buildroot}%{_docdir}/%{name}/modules/ 2>/dev/null || :

%check

%files
%{_bindir}/bsh
%{_datadir}/bushscript/std/*.js
%doc docs/*
%license LICENSE

%changelog

