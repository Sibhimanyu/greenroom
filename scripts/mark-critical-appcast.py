#!/usr/bin/env python3
"""Mark exactly the specified Sparkle build as critical; fail closed if missing."""
import re
import sys
import xml.etree.ElementTree as ET

path, build, minimum = sys.argv[1:]
if not re.fullmatch(r'\d+(?:\.\d+)*', minimum):
    raise SystemExit('invalid minimum build')
namespace = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle', namespace)
name = lambda local: '{%s}%s' % (namespace, local)
tree = ET.parse(path)
matches = [item for item in tree.findall('./channel/item') if item.findtext(name('version')) == build]
if len(matches) != 1:
    raise SystemExit('expected exactly one matching appcast build')
item = matches[0]
for field in ('criticalUpdate', 'minimumAutoupdateVersion'):
    for old in item.findall(name(field)):
        item.remove(old)
# Critical only for builds older than the minimum: an app that still works is offered the update as usual.
ET.SubElement(item, name('criticalUpdate')).set(name('version'), minimum)
ET.SubElement(item, name('minimumAutoupdateVersion')).text = minimum
tree.write(path, encoding='utf-8', xml_declaration=True)
