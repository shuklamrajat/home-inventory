Pod::Spec.new do |s|
  s.name             = 'phone_bridge'
  s.version          = '0.1.0'
  s.summary          = 'Local reminders and region formats for the apps.'
  s.homepage         = 'https://shuklamrajat.github.io/widdle-privacy/'
  s.license          = { :type => 'Proprietary' }
  s.author           = 'Devs at Widdle Studios'
  s.source           = { :path => '.' }
  s.source_files     = 'phone_bridge/Sources/phone_bridge/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'
end
